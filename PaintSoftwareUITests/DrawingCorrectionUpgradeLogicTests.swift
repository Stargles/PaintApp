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
}
