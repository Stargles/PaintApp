import XCTest
import UIKit

/// The launch repair that writes in-between recipes in the current format (TODO 40). One package it
/// cannot read or copy never blocks the others, and the library is finished only when each package
/// was converted or is not one to convert.
@MainActor
final class DrawingCorrectionUpgradeLogicTests: XCTestCase {
    private var root: URL!
    private var savedSettings: AppSettings!
    private var suite: String!
    private var locked: [URL] = []
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("upgrade-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        ProjectBackupManager.rootDirectoryOverride = root
        savedSettings = ProjectBackupManager.settings
        suite = "drawing-upgrade-\(UUID())"
        ProjectBackupManager.settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    override func tearDownWithError() throws {
        ProjectBackupManager.trashRetentionInterval = 7 * 24 * 60 * 60
        for url in locked { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
        ProjectBackupManager.settings = savedSettings
        UserDefaults().removePersistentDomain(forName: suite)
        ProjectBackupManager.rootDirectoryOverride = nil
        try fm.removeItem(at: root)
    }

    private var marker: URL { root.appendingPathComponent(".drawing-corrections-v2") }

    private func lock(_ url: URL, _ mode: Int) throws {
        locked.append(url)
        try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    private func unlock(_ url: URL) throws {
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// A saved scene holding one in-between, its recipe rewritten as the previous build wrote it.
    private func previousScene(_ name: String) throws -> (url: URL, id: UUID, recipe: Data) {
        let size = CanvasFixture.canvasSize
        let m = CanvasFixture.manager(layerCount: 1)
        m.addVectorLayer()
        let cels = (0..<3).map {
            Cel(id: UUID(), startFrame: $0 * 4, frameCount: 4, raster: .empty(size: size), vector: .empty(size: size))
        }
        m.layers[1].cels = cels
        for (cel, x) in [(cels[0], 12.0), (cels[2], 28.0)] {
            let samples = (0...24).map { VectorSample(x: x + CGFloat($0), y: 32, pressure: 1) }
            cel.vector?.addStroke(VectorStroke(id: UUID(), brush: TestBrushes.hardRound,
                color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 4, opacity: 1,
                samples: StrokeSamples(samples, channels: .pressureOnly)))
        }
        m.enterInterpolateMode()
        for cel in [cels[0], cels[2]] { m.toggleInterpolationReference(celID: cel.id, inLayer: m.layers[1].id) }
        XCTAssertNil(m.interpolate(mode: .generate, layerIndex: 1, celIndex: 1))
        let url = ProjectStore.createNewProjectURL(name: name)
        let saved = expectation(description: "saved")
        ProjectStore.save(m, to: url) { _ in saved.fulfill() }
        wait(for: [saved], timeout: 30)
        let sidecar = try XCTUnwrap(ProjectRecipeMetadata.reader(in: url).urls.first)
        var old = try ProjectRecipeMetadata.object(at: sidecar)
        old["geometryVersion"] = 1
        old.removeValue(forKey: "correction")
        let data = try JSONSerialization.data(withJSONObject: old)
        try data.write(to: sidecar, options: .atomic)
        XCTAssertFalse(ProjectBackupManager.validateProject(at: url), "PREMISE: the current decoder refuses it")
        return (url, m.projectID, data)
    }

    private func recipe(of package: URL) throws -> Data {
        try Data(contentsOf: XCTUnwrap(ProjectRecipeMetadata.reader(in: package).urls.first))
    }

    private func opens(_ package: URL, file: StaticString = #filePath, line: UInt = #line) {
        let loaded = ProjectStore.load(from: package)
        XCTAssertNotNil(loaded?.layers.first { $0.cels.count == 3 }?.cels[1].interpolation,
                        "\(package.lastPathComponent) opens with its in-between", file: file, line: line)
    }

    private func updateCopies(_ id: UUID) -> [URL] {
        let names = (try? fm.contentsOfDirectory(atPath: ProjectBackupManager.backupsDirectory(projectID: id).path)) ?? []
        return names.filter { $0.hasPrefix("preupdate-") }
            .map { ProjectBackupManager.backupsDirectory(projectID: id).appendingPathComponent($0) }
    }

    /// E2: a package whose files cannot be read at launch is not taken for one with nothing to convert.
    /// The pass throws — which stops the restore that would replace it — the others are converted, the
    /// library is not marked finished, and the next launch converts it.
    func testUnreadablePackageIsTriedAgainNextLaunch() throws {
        let unread = try previousScene("Unread"), other = try previousScene("Other")
        try lock(unread.url, 0o000)
        XCTAssertThrowsError(try ProjectBackupManager.upgradeDrawingCorrections(), "an unread package is not finished")
        XCTAssertFalse(fm.fileExists(atPath: marker.path), "the library is not marked finished")
        opens(other.url)
        try unlock(unread.url)
        XCTAssertEqual(try recipe(of: unread.url), unread.recipe, "nothing was written to the unread package")
        try ProjectBackupManager.upgradeDrawingCorrections()
        XCTAssertTrue(fm.fileExists(atPath: marker.path))
        opens(unread.url)
        XCTAssertEqual(updateCopies(unread.id).count, 1, "its copy was taken before it changed")
        for copy in updateCopies(unread.id) + updateCopies(other.id) { opens(copy) }
    }

    /// E3: a version the repair cannot copy leaves only that project as it was. The others are
    /// converted, a failing launch makes no second copy of them, and once the copy can be made the
    /// project is converted too.
    func testFailedCopyLeavesOnlyThatProjectUnconverted() throws {
        let stuck = try previousScene("Stuck"), other = try previousScene("Other")
        let backups = ProjectBackupManager.backupsDirectory(projectID: stuck.id)
        try lock(backups, 0o555)
        for _ in 0..<2 {
            XCTAssertThrowsError(try ProjectBackupManager.upgradeDrawingCorrections())
            XCTAssertFalse(fm.fileExists(atPath: marker.path))
            opens(other.url)
            XCTAssertEqual(try recipe(of: stuck.url), stuck.recipe, "nothing is converted without its copy")
            XCTAssertEqual(updateCopies(other.id).count, 1, "a failing launch copies only what is missing")
        }
        try unlock(backups)
        try ProjectBackupManager.upgradeDrawingCorrections()
        XCTAssertTrue(fm.fileExists(atPath: marker.path))
        opens(stuck.url)
        XCTAssertEqual(updateCopies(stuck.id).count, 1)
        XCTAssertEqual(updateCopies(other.id).count, 1)
        for copy in updateCopies(stuck.id) + updateCopies(other.id) { opens(copy) }
    }

    /// E3: a link in Projects, Backups or Trash is not ours and is never followed. It does not stop the
    /// repair of the packages around it in all three folders.
    func testLinksInEveryFolderDoNotStopTheRepair() throws {
        let live = try previousScene("Live")
        let kept = ProjectBackupManager.backupsDirectory(projectID: live.id).appendingPathComponent("before.paintproj")
        let trashed = ProjectBackupManager.trashDirectory.appendingPathComponent("Old.paintproj")
        for version in [kept, trashed] { try fm.copyItem(at: live.url, to: version) }
        let outside = root.appendingPathComponent("Shared", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        for folder in [ProjectBackupManager.projectsDirectory, ProjectBackupManager.backupsRootDirectory,
                       ProjectBackupManager.trashDirectory] {
            try fm.createSymbolicLink(at: folder.appendingPathComponent("Linked.paintproj"), withDestinationURL: live.url)
            try fm.createSymbolicLink(at: folder.appendingPathComponent("Shared"), withDestinationURL: outside)
        }
        try ProjectBackupManager.upgradeDrawingCorrections()
        XCTAssertTrue(fm.fileExists(atPath: marker.path))
        for version in [live.url, kept, trashed] { opens(version) }
        XCTAssertEqual(updateCopies(live.id).count, 1)
    }

    /// A launch cut short: the project was converted and its copy taken, the copy in Backups was not
    /// converted yet, and a second copy was being made when the app stopped. The next launch finishes
    /// both without a fresh copy and leaves no half-made one behind.
    func testInterruptedRepairFinishesWithoutCopyingAgain() throws {
        let live = try previousScene("Live")
        let fresh = try previousScene("Fresh")
        let half = ProjectBackupManager.backupsDirectory(projectID: fresh.id).appendingPathComponent(".preupdate-copy")
        try fm.createDirectory(at: half, withIntermediateDirectories: true)
        try Data("partial".utf8).write(to: half.appendingPathComponent("manifest.json"))
        try ProjectBackupManager.keepUpdateCopy(of: live.url, inLibrary: root)
        try ProjectRecipeMetadata.upgradeRecipes(in: live.url) {}
        let copy = try XCTUnwrap(updateCopies(live.id).first)
        XCTAssertEqual(try recipe(of: copy), live.recipe, "PREMISE: the copy is the previous build's")
        try ProjectBackupManager.upgradeDrawingCorrections()
        XCTAssertEqual(updateCopies(live.id), [copy], "the finished copy was not made again")
        XCTAssertEqual(updateCopies(fresh.id).count, 1)
        XCTAssertFalse(fm.fileExists(atPath: half.path), "the copy cut short is gone")
        for version in [live.url, copy, fresh.url] + updateCopies(fresh.id) { opens(version) }
    }

    // MARK: - A launch over a library the previous build wrote

    /// Every recipe in `package` as the previous build wrote it: version 1, no correction.
    private func writePreviousFormat(_ package: URL) throws {
        for sidecar in try ProjectRecipeMetadata.reader(in: package).urls {
            var old = try ProjectRecipeMetadata.object(at: sidecar)
            old["geometryVersion"] = 1
            old.removeValue(forKey: "correction")
            try JSONSerialization.data(withJSONObject: old).write(to: sidecar, options: .atomic)
        }
    }

    /// A scene and every version of it in Backups, as the previous build left them.
    private func previousLibraryScene(_ name: String) throws -> (url: URL, id: UUID, recipe: Data) {
        let scene = try previousScene(name)
        let history = ProjectBackupManager.allProjectPackages(in: ProjectBackupManager.backupsDirectory(projectID: scene.id))
        XCTAssertFalse(history.isEmpty, "PREMISE: the save left versions in Backups")
        for version in history { try writePreviousFormat(version) }
        return scene
    }

    /// What the previous build could read: its recipe decoder differs from this one only in requiring
    /// version 1 and no correction (a6fa2e45 InterpolationRecipe.swift), so a package it reads has every
    /// recipe so, and nothing else this test changes.
    private func previousBuildReads(_ package: URL) -> Bool {
        guard ProjectBackupManager.manifestID(at: package) != nil,
              let urls = try? ProjectRecipeMetadata.reader(in: package).urls else { return false }
        return urls.allSatisfy { url in
            guard let object = try? ProjectRecipeMetadata.object(at: url) else { return false }
            return object["geometryVersion"] as? Int == 1 && object["correction"] == nil
        }
    }

    /// Every regular file under the library, by path relative to it, with its bytes.
    private func files(under directory: URL) -> [String: Data] {
        var result: [String: Data] = [:]
        let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let data = try? Data(contentsOf: url) else { continue }
            result[String(url.path.dropFirst(directory.path.count))] = data
        }
        return result
    }

    private var trashedPackages: [URL] { ProjectBackupManager.allProjectPackages(in: ProjectBackupManager.trashDirectory) }

    /// F1: the first launch of this build changes no file the previous build wrote — the live scene,
    /// its versions in Backups and a scene in Trash — and its "Before app update" copy is the previous
    /// build's bytes, so a previous build put back can read every one of them.
    func testLaunchLeavesEveryVersionAsThePreviousBuildWroteIt() throws {
        let fox = try previousLibraryScene("Fox")
        let thrown = try previousLibraryScene("Thrown")
        XCTAssertNotNil(ProjectBackupManager.moveToTrash(thrown.url, tag: "deleted"))
        let before = files(under: root)
        ProjectBackupManager.runStartupMaintenance()
        let after = files(under: root)
        for (path, data) in before where !path.hasSuffix("origin.name") {
            XCTAssertEqual(after[path], data, "\(path) is as the previous build wrote it")
        }
        let copy = try XCTUnwrap(updateCopies(fox.id).first, "the Before app update copy was made")
        XCTAssertEqual(try recipe(of: copy), fox.recipe, "the copy is the previous build's bytes")
        let library = ProjectBackupManager.allProjectPackages(in: root)
        XCTAssertEqual(library.count, before.keys.filter { $0.hasSuffix("/manifest.json") }.count + 1)
        for package in library { XCTAssertTrue(previousBuildReads(package), "\(package.path) reads in the previous build") }
        for package in [fox.url, copy] { opens(package) }
    }

    /// The previous build put back after the artist saved in this one. Its launch repair takes the newest
    /// version it can read; that must be the scene as it was when this build arrived. And this build can
    /// still restore the Before app update copy, which stays as it was.
    func testPreviousBuildPutBackFindsTheSceneFromBeforeTheUpdate() throws {
        let fox = try previousLibraryScene("Fox")
        ProjectBackupManager.runStartupMaintenance()
        let m = try XCTUnwrap(ProjectStore.load(from: fox.url))
        let saved = expectation(description: "saved")
        ProjectStore.save(m, to: fox.url) { _ in saved.fulfill() }
        wait(for: [saved], timeout: 30)
        XCTAssertFalse(previousBuildReads(fox.url), "PREMISE: a save in this build writes the new format")
        let readable = ProjectBackupManager.listBackups(forProjectAt: fox.url).filter { $0.isValid && previousBuildReads($0.url) }
        let chosen = try XCTUnwrap(readable.first, "the previous build finds a version it can read")
        XCTAssertEqual(try recipe(of: chosen.url), fox.recipe, "and it is the scene from before the update")

        let copy = try XCTUnwrap(updateCopies(fox.id).first)
        XCTAssertTrue(ProjectBackupManager.restoreBackup(at: copy, toProjectAt: fox.url))
        opens(fox.url)
        XCTAssertEqual(try recipe(of: copy), fox.recipe, "restoring reads the copy and never rewrites it")
        XCTAssertTrue(previousBuildReads(copy))
    }

    /// F2: a scene in the previous format arrives after this build has settled — copied in through Files,
    /// synced from another device, or saved by an older build after a rollback, when its versions in
    /// Backups are in the new format. Two launches later it is still the artist's newest work, untouched,
    /// and it opens with its in-between.
    func testLateArrivalIsNeverReplacedByAnOlderVersion() throws {
        ProjectBackupManager.runStartupMaintenance()
        let late = try previousLibraryScene("Late")
        let rolled = try previousScene("Rolled")
        XCTAssertTrue(ProjectBackupManager.listBackups(forProjectAt: rolled.url).contains { $0.isValid },
                      "PREMISE: Rolled has a new-format version the repair could put over it")
        for _ in 0..<2 { ProjectBackupManager.runStartupMaintenance() }
        XCTAssertEqual(trashedPackages, [], "nothing was replaced")
        for scene in [late, rolled] {
            XCTAssertEqual(try recipe(of: scene.url), scene.recipe, "\(scene.url.lastPathComponent) is untouched")
            opens(scene.url)
        }
    }

    /// A scene not downloaded yet (iCloud leaves `.name.icloud` in place of the file) or one the system
    /// will not read right now is left as it is, never replaced; once it can be read it opens.
    func testPackageThatCannotBeReadYetIsLeftAloneAndOpensOnceItCan() throws {
        let cloud = try previousScene("Cloud"), locked = try previousScene("Locked")
        ProjectBackupManager.runStartupMaintenance()
        let sidecar = try XCTUnwrap(ProjectRecipeMetadata.reader(in: cloud.url).urls.first)
        let placeholder = sidecar.deletingLastPathComponent().appendingPathComponent(".\(sidecar.lastPathComponent).icloud")
        try fm.moveItem(at: sidecar, to: placeholder)
        let lockedRecipe = try XCTUnwrap(ProjectRecipeMetadata.reader(in: locked.url).urls.first)
        try lock(lockedRecipe, 0o000)
        for _ in 0..<2 { ProjectBackupManager.runStartupMaintenance() }
        XCTAssertEqual(trashedPackages, [], "neither was replaced while it could not be read")
        XCTAssertTrue(fm.fileExists(atPath: placeholder.path))
        try fm.moveItem(at: placeholder, to: sidecar)
        try unlock(lockedRecipe)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: lockedRecipe.path)
        ProjectBackupManager.runStartupMaintenance()
        XCTAssertEqual(trashedPackages, [])
        for scene in [cloud, locked] {
            XCTAssertEqual(try recipe(of: scene.url), scene.recipe)
            opens(scene.url)
        }
    }

    /// F3: an old scene in Trash that cannot be read, and a version that cannot be copied, at every
    /// launch. The rest of the upkeep still runs each time: expired Trash is emptied.
    func testRepeatedFailureDoesNotStopTheRestOfTheUpkeep() throws {
        let live = try previousLibraryScene("Live")
        let stuck = try previousLibraryScene("Stuck")
        let unread = try previousLibraryScene("Unread")
        let unreadInTrash = try XCTUnwrap(ProjectBackupManager.moveToTrash(unread.url, tag: "deleted"))
        try lock(unreadInTrash, 0o000)
        try lock(ProjectBackupManager.backupsDirectory(projectID: stuck.id), 0o555)
        for launch in 0..<2 {
            let expired = ProjectBackupManager.trashDirectory
                .appendingPathComponent("Expired \(launch)__deleted__\(ProjectBackupManager.timestampString()).paintproj")
            try fm.copyItem(at: live.url, to: expired)
            ProjectBackupManager.trashRetentionInterval = -1
            ProjectBackupManager.runStartupMaintenance()
            ProjectBackupManager.trashRetentionInterval = 7 * 24 * 60 * 60
            XCTAssertFalse(fm.fileExists(atPath: expired.path), "launch \(launch): expired Trash was emptied")
            XCTAssertTrue(fm.fileExists(atPath: unreadInTrash.path))
            XCTAssertEqual(try recipe(of: stuck.url), stuck.recipe, "the project without its copy is unchanged")
            opens(live.url)
        }
        try unlock(ProjectBackupManager.backupsDirectory(projectID: stuck.id))
        ProjectBackupManager.runStartupMaintenance()
        XCTAssertEqual(updateCopies(stuck.id).count, 1, "the copy is made once it can be")
    }

    /// The app stopped at each step a launch takes: a copy half made, a copy made before the build was
    /// recorded as seen, and a save of the scene half written beside it. The next launch removes what was
    /// cut short, makes no second copy, and changes nothing the previous build wrote.
    func testKillAtEachLaunchStepResumes() throws {
        let fox = try previousLibraryScene("Fox")
        let half = ProjectBackupManager.backupsDirectory(projectID: fox.id).appendingPathComponent(".preupdate-copy")
        try fm.createDirectory(at: half, withIntermediateDirectories: true)
        try Data("partial".utf8).write(to: half.appendingPathComponent("manifest.json"))
        let saving = fox.url.deletingLastPathComponent().appendingPathComponent(".saving-\(UUID().uuidString).paintproj")
        try fm.copyItem(at: fox.url, to: saving)
        try Data("partial".utf8).write(to: saving.appendingPathComponent("manifest.json"))
        ProjectBackupManager.runStartupMaintenance()
        let copy = try XCTUnwrap(updateCopies(fox.id).first)
        XCTAssertFalse(fm.fileExists(atPath: half.path), "the copy cut short is gone")
        XCTAssertFalse(fm.fileExists(atPath: saving.path), "the save cut short is gone")
        ProjectBackupManager.settings.lastAppSignature = nil
        ProjectBackupManager.runStartupMaintenance()
        XCTAssertEqual(updateCopies(fox.id), [copy], "a launch cut short before the build was recorded copies nothing again")
        for package in [fox.url, copy] {
            XCTAssertEqual(try recipe(of: package), fox.recipe)
            opens(package)
        }
    }

    // MARK: - What a launch reads

    private func regularFiles(under directory: URL) -> [String] {
        var result: [String] = []
        let enumerator = fm.enumerator(atPath: directory.path)
        while let relative = enumerator?.nextObject() as? String {
            var info = stat()
            guard lstat(directory.path + "/" + relative, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            result.append(relative)
        }
        return result
    }

    private static let agedAccess = time_t(978_307_200)

    /// Sets every file's access time far back, keeping its modification time; returns what it aged.
    private func ageAccessTimes(under directory: URL) -> [String] {
        let files = regularFiles(under: directory)
        for relative in files {
            let path = directory.path + "/" + relative
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            var times = [timeval(tv_sec: Self.agedAccess, tv_usec: 0),
                         timeval(tv_sec: info.st_mtimespec.tv_sec, tv_usec: Int32(info.st_mtimespec.tv_nsec / 1000))]
            XCTAssertEqual(utimes(path, &times), 0)
        }
        return files
    }

    private func wasRead(_ relative: String, under directory: URL) -> Bool {
        var info = stat()
        return lstat(directory.path + "/" + relative, &info) == 0 && info.st_atimespec.tv_sec > Self.agedAccess
    }

    /// Requirement: the first launch on 1,000 projects reads no more than the candidate did, and a
    /// settled launch walks no history. Reads are counted by access time; the first assertion checks
    /// that a read moves it on this volume. No version in Backups or Trash is opened at either launch,
    /// and each live scene's manifest and recipe are what the launch reads.
    func testThousandProjectLaunchReadsNoHistory() throws {
        let probe = root.appendingPathComponent("probe.json")
        try Data("{}".utf8).write(to: probe)
        _ = ageAccessTimes(under: root)
        _ = try Data(contentsOf: probe)
        XCTAssertTrue(wasRead("probe.json", under: root), "PREMISE: a read moves the access time here")
        try fm.removeItem(at: probe)

        let base = try previousLibraryScene("Base")
        let baseHistory = ProjectBackupManager.backupsDirectory(projectID: base.id)
        for index in 1..<1000 {
            let id = UUID()
            let package = ProjectBackupManager.projectsDirectory.appendingPathComponent("Scene \(index).paintproj")
            try fm.copyItem(at: base.url, to: package)
            var manifest = try ProjectRecipeMetadata.object(at: package.appendingPathComponent("manifest.json"))
            manifest["id"] = id.uuidString
            try JSONSerialization.data(withJSONObject: manifest).write(to: package.appendingPathComponent("manifest.json"))
            try fm.copyItem(at: baseHistory, to: ProjectBackupManager.backupsRootDirectory.appendingPathComponent(id.uuidString))
        }
        for index in 0..<100 {
            try fm.copyItem(at: base.url, to: ProjectBackupManager.trashDirectory
                .appendingPathComponent("Base \(index)__deleted__\(ProjectBackupManager.timestampString()).paintproj"))
        }
        let recipes = Set(try ProjectBackupManager.allProjectPackages(in: root).flatMap { package in
            try ProjectRecipeMetadata.reader(in: package).urls.map { String($0.path.dropFirst(root.path.count + 1)) }
        })
        for launch in ["first", "settled"] {
            let aged = ageAccessTimes(under: root)
            ProjectBackupManager.runStartupMaintenance()
            let read = aged.filter { wasRead($0, under: root) }
            func count(_ folder: String, _ kind: (String) -> Bool) -> Int {
                read.filter { $0.hasPrefix(folder + "/") && kind($0) }.count
            }
            let manifest = { (path: String) in path.hasSuffix("/manifest.json") }
            let recipe = { (path: String) in recipes.contains(path) }
            let summary = ["Projects", "Backups", "Trash"].map {
                "\($0): \(count($0, manifest)) manifests, \(count($0, recipe)) recipes"
            }.joined(separator: "; ")
            add(XCTAttachment(string: "\(launch) launch read — \(summary)"))
            print("LAUNCH-READS \(launch): \(summary)")
            XCTAssertEqual(count("Backups", { manifest($0) || recipe($0) }), 0, "\(launch): no version in Backups is opened")
            XCTAssertEqual(count("Trash", { manifest($0) || recipe($0) }), 0, "\(launch): nothing in Trash is opened")
            XCTAssertEqual(count("Projects", manifest), 1000)
            XCTAssertEqual(count("Projects", recipe), 1000)
        }
        XCTAssertEqual(trashedPackages.count, 100)
    }
}
