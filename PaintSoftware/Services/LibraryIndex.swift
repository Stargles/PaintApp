import Foundation

/// **Every shot and film in the library, by id** — FILM_AND_SOUND.md §2.6, how a film finds what it cuts.
///
/// A film names a shot (`ShotRef`) or a scene's film (`FilmRef`) by id and by a path hint relative to the
/// film's own folder, and resolves **path hint first, id second**: the hint tells apart the two copies of a
/// folder duplicated in Files (both carry the same ids, and each film must find its own folder's shots);
/// the id finds a shot renamed or moved in the app. One walk builds it, the walk the launch pass already
/// makes over the tree; it is rebuilt, never patched.
nonisolated struct LibraryIndex: Equatable {
    /// Every package of each id, in walk order. Two packages share an id only when a folder was copied
    /// outside the app.
    private(set) var locations: [UUID: [URL]]

    init(locations: [UUID: [URL]]) {
        self.locations = locations.mapValues { $0.map(\.standardizedFileURL) }
    }

    /// Reads every shot's and film's id under `root` (a package whose id cannot be read is left out: it
    /// cannot be the one a film means).
    static func build(under root: URL) -> LibraryIndex {
        var locations: [UUID: [URL]] = [:]
        for package in ProjectBackupManager.allProjectPackages(in: root) {
            if let id = ProjectBackupManager.manifestID(at: package) { locations[id, default: []].append(package) }
        }
        for package in ProjectBackupManager.allPackages(in: root, pathExtension: ProjectBackupManager.filmExtension) {
            if let id = FilmStore.filmID(at: package) { locations[id, default: []].append(package) }
        }
        return LibraryIndex(locations: locations)
    }

    enum Resolution: Equatable {
        /// Where the hint says.
        case found(URL)
        /// Not at the hint, but inside the film's folder under another name or sub-folder: `pathHint` is
        /// the hint to write back.
        case moved(URL, pathHint: String)
        /// Only outside the film's folder: the clip keeps playing it, marked *outside this folder* (§2.5).
        case outsideFolder(URL)
        /// Nowhere: the clip is a *missing shot* card of its last-read length.
        case missing
    }

    /// **Finds package `id` for a film in `folder` that last saw it at `pathHint`.**
    func resolve(id: UUID, pathHint: String, from folder: URL) -> Resolution {
        let candidates = (locations[id] ?? []).sorted { $0.path < $1.path }
        let hinted = folder.appendingPathComponent(pathHint).standardizedFileURL
        if candidates.contains(hinted) { return .found(hinted) }
        for candidate in candidates {
            if let hint = Self.pathHint(for: candidate, from: folder) { return .moved(candidate, pathHint: hint) }
        }
        return candidates.first.map(Resolution.outsideFolder) ?? .missing
    }

    /// The path of `package` relative to `folder` ("Shot 1.paintproj", "Scene 2/Film.paintfilm"), or nil when
    /// it is not inside `folder`.
    static func pathHint(for package: URL, from folder: URL) -> String? {
        guard let components = ProjectBackupManager.folderComponents(of: package.deletingLastPathComponent(), under: folder)
        else { return nil }
        return (components + [package.lastPathComponent]).joined(separator: "/")
    }
}
