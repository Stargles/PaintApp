import Foundation

/// **A folder's film on disk: `<Folder>/Film.paintfilm/`** — FILM_AND_SOUND.md §2.6.
///
/// The package holds `film.json` (a `FilmEdit` under a format number), `audio/` (each sound file the film
/// uses, copied whole — VIDEO §6's rule) and `peaks/` (waveform caches, derived, safe to delete). It is
/// saved the way a project is — staged beside the live package, validated, then swapped in — and keeps
/// the same safety net: the replaced package becomes a dated version in `Backups/<filmID>/` (thinned by
/// `VersionRetention`), `latest.paintfilm` is the last saved state, and delete is a move to Recently
/// Deleted under the folder path it came from. `ProjectBackupManager` knows the package type
/// (`filmExtension`), so no walker descends into one and no gallery lists one as a folder.
///
/// **The decoder knows one format and fails loudly** (AGENTS: his scenes are real): an unknown format, a
/// film that does not validate, or a sound file the film names and the package lacks is an error, never
/// an empty film.
nonisolated enum FilmStore {
    static let packageName = "Film.\(ProjectBackupManager.filmExtension)"
    static let filmFileName = "film.json"
    static let audioDirectoryName = "audio"
    static let peaksDirectoryName = "peaks"
    /// `film.json`'s format. A change to it ships a one-shot repair and raises this (AGENTS).
    static let format = 1

    enum Failure: Error, Equatable {
        case unreadable(String)
        case unknownFormat(Int)
        case invalid(String)
        /// The film names a sound file that is neither in the package nor being imported.
        case missingSound(String)
        case writeFailed(String)
        /// The live package could be neither stashed as a version nor left alone: nothing was written.
        case stashFailed
    }

    private struct FilmFile: Codable {
        let format: Int
        let film: FilmEdit
    }

    /// The film package of `folder` (which may not exist yet).
    static func packageURL(inFolder folder: URL) -> URL {
        folder.appendingPathComponent(packageName, isDirectory: true)
    }

    // MARK: - Read

    /// **Reads a film package, strictly.**
    static func load(from package: URL) throws -> FilmEdit {
        let data: Data
        do { data = try Data(contentsOf: package.appendingPathComponent(filmFileName)) }
        catch { throw Failure.unreadable(error.localizedDescription) }
        let format: Int
        do { format = try JSONDecoder().decode(FormatOnly.self, from: data).format }
        catch { throw Failure.unreadable(String(describing: error)) }
        guard format == Self.format else { throw Failure.unknownFormat(format) }
        let film: FilmEdit
        do { film = try JSONDecoder().decode(FilmFile.self, from: data).film }
        catch { throw Failure.unreadable(String(describing: error)) }
        do { try film.validate() } catch { throw Failure.invalid(String(describing: error)) }
        let audio = package.appendingPathComponent(audioDirectoryName, isDirectory: true)
        for name in try soundFileNames(of: film)
        where !FileManager.default.fileExists(atPath: audio.appendingPathComponent(name).path) {
            throw Failure.missingSound(name)
        }
        return film
    }

    private struct FormatOnly: Decodable { let format: Int }
    private struct IDOnly: Decodable {
        struct Film: Decodable { let id: UUID }
        let film: Film
    }

    /// The film's id, or nil when `film.json` is missing or unreadable — the tolerant read the trash and
    /// history census and the id index use.
    static func filmID(at package: URL) -> UUID? {
        guard let data = try? Data(contentsOf: package.appendingPathComponent(filmFileName)) else { return nil }
        return (try? JSONDecoder().decode(IDOnly.self, from: data))?.film.id
    }

    /// Every sound file the film's clips name. A name is one file in `audio/`: a path in it is a damaged or
    /// hostile file, refused rather than followed.
    private static func soundFileNames(of film: FilmEdit) throws -> Set<String> {
        let names = Set(film.sound.flatMap(\.clips).map(\.asset.fileName))
        for name in names where name.isEmpty || name == "." || name == ".." || name.contains("/") {
            throw Failure.invalid("sound file name \"\(name)\"")
        }
        return names
    }

    // MARK: - Save

    /// **Saves `film` to `package`**: stage beside it, validate the staged package by reading it back, stash
    /// the live one as a version (`stash`, as a project's save does), swap. `importing` maps sound files the
    /// film names and the package does not hold yet (by `SoundAssetID.fileName`) to where they are now; they
    /// are copied in whole. Sound
    /// files no clip names any more are left out — the version stashed before this save still holds them.
    static func save(_ film: FilmEdit, to package: URL, importing: [String: URL] = [:],
                     stash: ProjectBackupManager.SaveStash) throws {
        do { try film.validate() } catch { throw Failure.invalid(String(describing: error)) }
        let fm = FileManager.default
        try ProjectStore.serializingPackageMutation {
            let staged = package.deletingLastPathComponent()
                .appendingPathComponent(".saving-film-\(UUID().uuidString).\(ProjectBackupManager.filmExtension)")
            defer { try? fm.removeItem(at: staged) }
            do {
                let audio = staged.appendingPathComponent(audioDirectoryName, isDirectory: true)
                try fm.createDirectory(at: audio, withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
                try encoder.encode(FilmFile(format: format, film: film))
                    .write(to: staged.appendingPathComponent(filmFileName), options: .atomic)
                let liveAudio = package.appendingPathComponent(audioDirectoryName, isDirectory: true)
                for name in try soundFileNames(of: film) {
                    let source = importing[name] ?? liveAudio.appendingPathComponent(name)
                    guard fm.fileExists(atPath: source.path) else { throw Failure.missingSound(name) }
                    guard ProjectBackupManager.cloneItem(at: source, to: audio.appendingPathComponent(name)) else {
                        throw Failure.writeFailed("could not copy \(name)")
                    }
                }
                let peaks = package.appendingPathComponent(peaksDirectoryName, isDirectory: true)
                if ProjectBackupManager.isDirectory(peaks) {
                    _ = ProjectBackupManager.cloneItem(at: peaks, to: staged.appendingPathComponent(peaksDirectoryName))
                }
            } catch let failure as Failure {
                throw failure
            } catch {
                throw Failure.writeFailed(error.localizedDescription)
            }
            _ = try load(from: staged)

            guard ProjectBackupManager.stashLiveProjectForSave(projectURL: package, projectID: film.id, stash: stash) else {
                throw Failure.stashFailed
            }
            do { try fm.moveItem(at: staged, to: package) }
            catch { throw Failure.writeFailed(error.localizedDescription) }
            ProjectBackupManager.refreshLatestSnapshot(projectURL: package, projectID: film.id)
            ProjectBackupManager.pruneBackups(forProjectID: film.id)
        }
    }

    // MARK: - Versions

    struct Version: Identifiable, Equatable {
        let url: URL
        var id: String { url.lastPathComponent }
        let label: String
        let date: Date
        let isLatest: Bool
    }

    /// **A film's restore points**, the last saved state first, then newest to oldest. Only those that
    /// read back are listed: a version that cannot be restored is not offered.
    static func versions(of package: URL) -> [Version] {
        guard let id = filmID(at: package) else { return [] }
        let directory = ProjectBackupManager.backupsRootDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        let latest = ProjectBackupManager.latestSnapshotURL(directory: directory, pathExtension: ProjectBackupManager.filmExtension)
        let rolling = ProjectBackupManager.rollingSlotFileName(pathExtension: ProjectBackupManager.filmExtension)
        return urls
            .filter { $0.pathExtension == ProjectBackupManager.filmExtension && (try? load(from: $0)) != nil }
            .map { url in
                let isLatest = url.lastPathComponent == latest.lastPathComponent
                let label = isLatest ? "Last saved state"
                    : url.lastPathComponent == rolling ? "Before last save" : "Before save"
                return Version(url: url, label: label, date: ProjectBackupManager.slotDate(url), isLatest: isLatest)
            }
            .sorted { $0.isLatest != $1.isLatest ? $0.isLatest : $0.date > $1.date }
    }

    /// **Puts a version back as the live film.** The version is checked before anything moves, and the live
    /// film it replaces goes to Recently Deleted, never away.
    static func restoreVersion(at version: URL, to package: URL) throws {
        _ = try load(from: version)
        let fm = FileManager.default
        try ProjectStore.serializingPackageMutation {
            let staged = package.deletingLastPathComponent()
                .appendingPathComponent(".saving-restore-\(UUID().uuidString).\(ProjectBackupManager.filmExtension)")
            defer { try? fm.removeItem(at: staged) }
            guard ProjectBackupManager.cloneItem(at: version, to: staged) else { throw Failure.writeFailed("could not stage the version") }
            _ = try load(from: staged)
            try swapIn(staged, at: package)
        }
    }

    // MARK: - Recently Deleted

    struct TrashedFilm: Identifiable, Equatable {
        let url: URL
        var id: String { url.path }
        /// The folder it was deleted from, below `Projects/`; empty is the top of the gallery.
        let origin: [String]
        let deletedAt: Date
    }

    /// Moves a film to Recently Deleted, filed under the folder path it was in.
    @discardableResult
    static func moveToTrash(_ package: URL) -> URL? {
        ProjectStore.serializingPackageMutation {
            ProjectBackupManager.moveToTrash(package, tag: "deleted")
        }
    }

    static func trashedFilms() -> [TrashedFilm] {
        let trash = ProjectBackupManager.trashDirectory
        let films = (try? ProjectBackupManager.projectPackages(in: trash, pathExtension: ProjectBackupManager.filmExtension)) ?? []
        return films.map { url in
            TrashedFilm(url: url,
                        origin: ProjectBackupManager.folderComponents(of: url.deletingLastPathComponent(), under: trash) ?? [],
                        deletedAt: ProjectBackupManager.parseTrashName(url.deletingPathExtension().lastPathComponent)?.date
                            ?? ProjectBackupManager.fileDate(url))
        }
        .sorted { $0.deletedAt > $1.deletedAt }
    }

    /// **Puts a deleted film back in the folder it came from** (the top of the gallery when that folder is
    /// gone). A folder holds one film: a film made there since goes to Recently Deleted in its place, so
    /// nothing is overwritten. Returns where the film is now.
    @discardableResult
    static func restoreFromTrash(_ trashed: URL) throws -> URL {
        _ = try load(from: trashed)
        return try ProjectStore.serializingPackageMutation {
            let origin = ProjectBackupManager.folderComponents(of: trashed.deletingLastPathComponent(),
                                                               under: ProjectBackupManager.trashDirectory) ?? []
            let wanted = origin.reduce(ProjectBackupManager.projectsDirectory) { $0.appendingPathComponent($1, isDirectory: true) }
            let folder = ProjectBackupManager.isDirectory(wanted) ? wanted : ProjectBackupManager.projectsDirectory
            let destination = packageURL(inFolder: folder)
            try swapIn(trashed, at: destination)
            ProjectBackupManager.pruneEmptyTrashFolders()
            return destination
        }
    }

    /// Moves `source` to `destination`, first sending a film already there to Recently Deleted ("replaced")
    /// and putting it back if the move fails.
    private static func swapIn(_ source: URL, at destination: URL) throws {
        let fm = FileManager.default
        var displaced: URL?
        if fm.fileExists(atPath: destination.path) {
            guard let trash = ProjectBackupManager.moveToTrash(destination, tag: "replaced") else {
                throw Failure.writeFailed("could not move the current film aside")
            }
            displaced = trash
        }
        do { try fm.moveItem(at: source, to: destination) }
        catch {
            if let displaced { try? fm.moveItem(at: displaced, to: destination) }
            throw Failure.writeFailed(error.localizedDescription)
        }
    }

    /// **Removes films deleted longer ago than `ProjectBackupManager.trashRetentionInterval`**, and the
    /// version history of each once no live or deleted film owns its id. Unknown ownership (a film whose id
    /// cannot be read) keeps every history, as the project purge does. Run at launch.
    static func purgeExpiredTrash(now: Date = Date()) {
        let fm = FileManager.default
        let trash = ProjectBackupManager.trashDirectory
        guard let films = try? ProjectBackupManager.projectPackages(in: trash, pathExtension: ProjectBackupManager.filmExtension)
        else { return }
        var removed: Set<UUID> = []
        for film in films {
            let deletedAt = ProjectBackupManager.parseTrashName(film.deletingPathExtension().lastPathComponent)?.date
                ?? ProjectBackupManager.fileDate(film)
            guard now.timeIntervalSince(deletedAt) > ProjectBackupManager.trashRetentionInterval else { continue }
            let id = filmID(at: film)
            if (try? fm.removeItem(at: film)) != nil, let id { removed.insert(id) }
        }
        if !removed.isEmpty,
           let live = try? filmIDs(in: ProjectBackupManager.projectsDirectory),
           let deleted = try? filmIDs(in: trash) {
            for id in removed.subtracting(live.union(deleted)) {
                try? fm.removeItem(at: ProjectBackupManager.backupsRootDirectory.appendingPathComponent(id.uuidString, isDirectory: true))
            }
        }
        ProjectBackupManager.pruneEmptyTrashFolders()
    }

    /// A complete census: any film whose id cannot be read makes the answer unknown (a throw).
    private static func filmIDs(in directory: URL) throws -> Set<UUID> {
        try Set(ProjectBackupManager.projectPackages(in: directory, pathExtension: ProjectBackupManager.filmExtension).map {
            guard let id = filmID(at: $0) else { throw Failure.unreadable($0.path) }
            return id
        })
    }
}
