import SwiftUI

struct GalleryView: View {
    var onOpenProject: (CanvasManager) -> Void
    /// The folder the new project should be created in — TODO (36). The gallery is the only thing
    /// that knows which branch of the tree the artist is looking at, and a "New Canvas" that always
    /// landed at the top level would make folders useless for the work they are actually doing.
    var onCreateNew: (URL) -> Void

    /// Where `path` starts — TODO (87), the folder the document just left lives in. Every other
    /// `@State` property keeps its own default; this is the one the caller gets to seed, exactly
    /// once, at the moment this view is created.
    init(onOpenProject: @escaping (CanvasManager) -> Void,
         onCreateNew: @escaping (URL) -> Void,
         initialPath: [String] = []) {
        self.onOpenProject = onOpenProject
        self.onCreateNew = onCreateNew
        _path = State(initialValue: initialPath)
    }

    @State private var projects: [ProjectSummary] = []
    @State private var folders: [ProjectStore.ProjectFolder] = []
    /// Where in the tree we are, root first. Empty means `Projects/` itself. Held as names rather
    /// than URLs so that a storage relocation under the artist's feet re-roots the same path instead
    /// of leaving a stale absolute URL pointing into the old library.
    ///
    /// **Seeded from `initialPath`, not always empty** — TODO (87): leaving a document reopens the
    /// gallery inside the folder it lives in rather than at the top of the tree. This is the gallery's
    /// own navigation state and nothing else touches it once the view exists; if the seeded folder has
    /// since been deleted or moved, `refresh()`'s own walk back to the nearest surviving ancestor
    /// (below) runs on the first `.onAppear` exactly as it would for any other vanished folder.
    ///
    /// **Kept app-wide** (`AppSettings.galleryFolder`, TODO (176)): every `refresh()` records where the
    /// gallery stands, so the next launch opens in the folder the artist was in.
    @State private var path: [String]
    @State private var projectPendingDeletion: ProjectSummary?
    @State private var folderPendingDeletion: ProjectStore.ProjectFolder?
    @State private var projectForVersions: ProjectSummary?
    @State private var projectToMove: ProjectSummary?
    @State private var showRecentlyDeleted = false
    @State private var showingUnrecoverableAlert = false
    @State private var showingStorage = false
    /// The folder whose tile shows its name as a field (`InlineNameField`), by `ProjectFolder.id`.
    @State private var renamingFolderID: String?
    @State private var problem: GalleryProblem?
    @State private var locationProblem: String? = ProjectLocation.status.problem
    /// Which project is opening, if any — see `GalleryOpenState` for the two rules it carries.
    @State private var openState = GalleryOpenState()

    /// The artist has seen the "inside the app" warning and answered it. Kept app-wide
    /// (`AppSettings.storageInvitationDismissed`, which `-resetGallery` forgets), because a warning that
    /// comes back every launch is one that stops being read.
    @State private var invitationDismissed = AppSettings.standard.storageInvitationDismissed
    /// What the launch could not finish for this build's update, said until the artist dismisses it
    /// (`AppSettings.updateNotice`).
    @State private var updateNotice = AppSettings.standard.updateNotice

    /// Shown only at the top of the tree, only when no folder has been chosen, and only once the
    /// artist has something to lose.
    private var showStorageInvitation: Bool {
        !invitationDismissed && !ProjectLocation.hasChosenFolder && locationProblem == nil
            && path.isEmpty && !projects.isEmpty
    }

    /// The directory the tiles on screen come from.
    private var currentDirectory: URL {
        path.reduce(ProjectStore.projectsDirectory) { $0.appendingPathComponent($1, isDirectory: true) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                VStack(spacing: 0) {
                    // **The banner is the whole of "a failed bookmark is surfaced, not swallowed".**
                    // It is not dismissible, it names the folder, and it says in as many words that
                    // work saved right now is going somewhere a reinstall can reach.
                    if let locationProblem {
                        Button {
                            showingStorage = true
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.yellow)
                                Text(locationProblem)
                                    .font(.footnote)
                                    .foregroundColor(.white)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                            }
                            .padding(12)
                            .background(Color.yellow.opacity(0.18))
                        }
                        .accessibilityIdentifier("gallery.locationProblemBanner")
                    }

                    // **Cold-start reachability.** A folder picker buried behind a toolbar glyph is a
                    // feature the artist has to already know about, and the three features this repo
                    // shipped unusable were all reachable only from a state you could not get to.
                    // This is the one sentence that says the default is dangerous, on the screen
                    // where the danger lives, and it goes away for good once they answer it either
                    // way — it is a warning, not a nag.
                    if showStorageInvitation {
                        HStack(spacing: 8) {
                            Image(systemName: "externaldrive.badge.exclamationmark")
                                .foregroundColor(.orange)
                            Text("Projects are saved inside the app. Reinstalling erases them.")
                                .font(.footnote)
                                .foregroundColor(.white)
                                .accessibilityIdentifier("gallery.storageInvitationText")
                            Spacer()
                            Button("Choose Folder") { showingStorage = true }
                                .font(.footnote.bold())
                                .accessibilityIdentifier("gallery.storageInvitationChoose")
                            Button {
                                AppSettings.standard.storageInvitationDismissed = true
                                invitationDismissed = true
                            } label: {
                                Image(systemName: "xmark")
                                    .accessibilityLabel("Dismiss")
                            }
                            .accessibilityIdentifier("gallery.storageInvitationDismiss")
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.orange.opacity(0.16))
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("gallery.storageInvitation")
                    }

                    if let updateNotice {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.yellow)
                            Text(updateNotice)
                                .font(.footnote)
                                .foregroundColor(.white)
                                .multilineTextAlignment(.leading)
                                .accessibilityIdentifier("gallery.updateNoticeText")
                            Spacer()
                            Button {
                                AppSettings.standard.updateNotice = nil
                                self.updateNotice = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .accessibilityLabel("Dismiss")
                            }
                            .accessibilityIdentifier("gallery.updateNoticeDismiss")
                        }
                        .padding(12)
                        .background(Color.yellow.opacity(0.18))
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("gallery.updateNotice")
                    }

                    if !path.isEmpty {
                        breadcrumb
                    }

                    // **The version label is in the flow, not floating over it.** It used to be a
                    // `VStack`/`Spacer` overlay pinned to the top-left of the whole screen, which put
                    // it at exactly the y the storage warning above now occupies — the two drew on
                    // top of each other, which is what the first screenshot of this feature showed.
                    // Nothing needed it to float; it only needed to be small and out of the way.
                    HStack {
                        Text(AppVersion.versionString)
                            .font(.caption)
                            .foregroundColor(.gray.opacity(0.6))
                            .accessibilityIdentifier("galleryBuildLabel")
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)

                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 16)], spacing: 16) {
                            Button(action: { onCreateNew(currentDirectory) }) {
                                VStack(spacing: 8) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 32))
                                    Text("New Canvas")
                                        .font(.caption)
                                }
                                .frame(width: 160, height: 160)
                                .background(Color.gray.opacity(0.2))
                                .cornerRadius(12)
                                .foregroundColor(.white)
                            }
                            .accessibilityIdentifier("gallery.newCanvasButton")

                            ForEach(folders, content: folderTile)

                            ForEach(projects) { project in
                                GalleryTileView(
                                    project: project,
                                    isOpening: openState.isOpening(project.id),
                                    onOpen: { project.state == .ready ? open(project) : revisit(project) },
                                    onDelete: { projectPendingDeletion = project },
                                    onShowVersions: { projectForVersions = project },
                                    onRecover: { revisit(project) },
                                    onMove: { projectToMove = project }
                                )
                            }
                        }
                        .padding()
                    }
                }
                .background(Color.black.ignoresSafeArea())
                .navigationTitle(path.last ?? "Gallery")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            createFolder()
                        } label: {
                            Image(systemName: "folder.badge.plus")
                                .accessibilityLabel("New Folder")
                        }
                        .accessibilityIdentifier("gallery.newFolderButton")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showingStorage = true
                        } label: {
                            Image(systemName: "externaldrive")
                                .accessibilityLabel("Storage")
                        }
                        .accessibilityIdentifier("gallery.storageButton")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showRecentlyDeleted = true
                        } label: {
                            Image(systemName: "trash")
                                .accessibilityLabel("Recently Deleted")
                        }
                        .accessibilityIdentifier("gallery.recentlyDeletedButton")
                    }
                }
            }
        }
        // Not a scrim over the grid, deliberately: the tile carries its own spinner, and a
        // full-screen cover would hide the one thing that says *which* project is opening. This is
        // only the "no second tap" half of `GalleryOpenState`, expressed where SwiftUI can enforce it
        // for the New Canvas button and the toolbar as well as for the tiles.
        .disabled(openState.isBusy)
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .projectLocationDidChange)) { _ in
            path = []
            refresh()
        }
        .sheet(item: $projectForVersions) { project in
            ProjectVersionsView(project: project, onRestored: { refresh() })
        }
        .sheet(item: $projectToMove) { project in
            ProjectMoveView(project: project, onMoved: { refresh() })
        }
        .sheet(isPresented: $showRecentlyDeleted) {
            RecentlyDeletedView(onRestored: { refresh() })
        }
        .sheet(isPresented: $showingStorage) {
            ProjectLocationView(onChanged: {
                path = []
                refresh()
            })
        }
        .alert("Delete this project?", isPresented: Binding(
            get: { projectPendingDeletion != nil },
            set: { if !$0 { projectPendingDeletion = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let project = projectPendingDeletion {
                    ProjectStore.delete(at: project.url)
                    refresh()
                }
                projectPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { projectPendingDeletion = nil }
        } message: {
            Text("It will be kept in Recently Deleted for 7 days.")
        }
        .alert("Delete this folder?", isPresented: Binding(
            get: { folderPendingDeletion != nil },
            set: { if !$0 { folderPendingDeletion = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let folder = folderPendingDeletion {
                    do { try ProjectStore.deleteFolder(at: folder.url) }
                    catch {
                        problem = GalleryProblem(title: "Couldn’t Delete Folder", message: error.localizedDescription)
                    }
                    refresh()
                }
                folderPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { folderPendingDeletion = nil }
        } message: {
            // Said as a count rather than as "and its contents", because the count is what makes an
            // artist stop. Every project inside goes to Recently Deleted individually, so all of it
            // is restorable — see `ProjectStore.deleteFolder`.
            let count = folderPendingDeletion?.projectCount ?? 0
            Text(count == 0
                 ? "The folder is empty."
                 : "The \(count) project\(count == 1 ? "" : "s") inside will be kept in Recently "
                   + "Deleted for 7 days.")
        }
        .alert("No Backup Available", isPresented: $showingUnrecoverableAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This project is damaged and no intact backup of it exists to restore from.")
        }
        .alert($problem)
    }

    private var breadcrumb: some View {
        HStack(spacing: 6) {
            Button {
                path.removeLast()
                refresh()
            } label: {
                Image(systemName: "chevron.left")
                Text(path.count == 1 ? "Gallery" : path[path.count - 2])
            }
            .accessibilityIdentifier("gallery.breadcrumbBack")
            Spacer()
            Text((["Projects"] + path).joined(separator: " / "))
                .font(.caption)
                .foregroundColor(.gray)
                .lineLimit(1)
                .truncationMode(.head)
                .accessibilityIdentifier("gallery.breadcrumbPath")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .foregroundColor(.white)
    }

    private func refresh() {
        // A folder that has gone (deleted from Files, or the library relocated under us) must not
        // leave the gallery staring at an empty directory with no way back: walk up until something
        // exists. `Projects/` itself is created on demand, so the loop always terminates.
        while !path.isEmpty && !ProjectBackupManager.isDirectory(currentDirectory) {
            path.removeLast()
        }
        AppSettings.standard.galleryFolder = path
        locationProblem = ProjectLocation.status.problem
        folders = ProjectStore.listFolders(in: currentDirectory)
        projects = ProjectStore.listProjects(in: currentDirectory)
    }

    /// New Folder makes the folder under its default name and puts its tile straight into rename, so the
    /// name is typed where the folder is shown (`InlineNameField`), and an artist content with the default
    /// has nothing more to do.
    private func createFolder() {
        do {
            let created = try ProjectStore.createFolder(in: currentDirectory)
            refresh()
            renamingFolderID = folders.first { $0.name == created.lastPathComponent }?.id
        } catch {
            problem = GalleryProblem(title: "Couldn’t Create Folder", message: error.localizedDescription)
        }
    }

    private func folderTile(_ folder: ProjectStore.ProjectFolder) -> some View {
        GalleryFolderTileView(
            folder: folder,
            isRenaming: renamingFolderID == folder.id,
            onOpen: { path.append(folder.name); refresh() },
            onRename: { renamingFolderID = folder.id },
            onCommitRename: { rename(folder, to: $0) },
            onEndRename: { renamingFolderID = nil },
            onDelete: { folderPendingDeletion = folder }
        )
    }

    private func rename(_ folder: ProjectStore.ProjectFolder, to name: String) {
        do {
            try ProjectStore.renameFolder(at: folder.url, to: name)
            refresh()
        } catch {
            problem = GalleryProblem(title: "Couldn’t Rename Folder", message: error.localizedDescription)
        }
    }

    /// Opens a project, having first put a spinner on the tile.
    ///
    /// **The spinner came first and the speed came second, in that order and on purpose.** An app
    /// that goes dead on the first tap of a session, with no indication it is doing anything, is
    /// indistinguishable from one that has crashed; that was fixed on its own so it did not have to
    /// wait for the work that shortens the wait. `loadInBackground` is that work (PERFORMANCE.md item
    /// 9(b)): the per-cel decode now runs on `ProjectStore.loadQueue`, spread over cores, so the main
    /// thread is free to *animate* the spinner rather than merely to have drawn it. What is still on
    /// the main actor is the `CanvasManager` assembly and the thumbnail walk.
    ///
    /// **The yield stays, and it is still load-bearing.** Setting `openState` marks the view dirty;
    /// SwiftUI renders that at the end of the current run-loop turn. `await Task.yield()` resumes on
    /// the main actor *after* that turn, so the spinner is on screen and committed before anything
    /// else happens. `loadInBackground` suspends immediately after its manifest read, which would
    /// usually be enough — but "usually" is not a guarantee about when a suspension point is reached,
    /// and one line is cheaper than depending on one.
    private func open(_ project: ProjectSummary) {
        guard openState.begin(project.id) else { return }
        Task { @MainActor in
            await Task.yield()
            var manager = await ProjectStore.loadInBackground(from: project.url)
            // **The one window TODO (57) part 2's rename leaves open, and six lines close it.** The
            // launch pass renames a package's directory to follow its title while the gallery is on
            // screen holding a listing taken before it; a tile tapped in that gap names a URL that no
            // longer exists, `loadInBackground` returns nil at its manifest read, and the artist gets
            // nothing at all. Re-list and try once more at whatever URL the *same project id* is at
            // now — id, not name, because the name is precisely what changed.
            if manager == nil {
                refresh()
                if let moved = projects.first(where: { $0.id == project.id && $0.url != project.url }) {
                    manager = await ProjectStore.loadInBackground(from: moved.url)
                }
            }
            // Unconditional, and before the screen switch: a package that fails to decode returns nil
            // and leaves the artist in the gallery, which must not be a gallery stuck behind a
            // spinner. See `GalleryOpenState`.
            openState.finish()
            if let manager { onOpenProject(manager) }
            // Listed as ready and not any more: said, rather than a tap that does nothing.
            else { problem = projects.first { $0.url == project.url }?.state.explanation(of: project.name) }
        }
    }

    /// A tap on a project that did not open when it was listed. It is looked at again first: its files may
    /// have arrived since, and only what it is now decides whether a version from Backups takes its place.
    private func revisit(_ project: ProjectSummary) {
        refresh()
        guard let now = projects.first(where: { $0.url == project.url }) else { return }
        switch now.state {
        case .ready: open(now)
        case .damaged: recover(now)
        case .notAvailableYet, .needsNewerApp: problem = now.state.explanation(of: now.name)
        }
    }

    private func recover(_ project: ProjectSummary) {
        if ProjectBackupManager.restoreNewestValidBackup(forProjectAt: project.url) {
            refresh()
        } else {
            showingUnrecoverableAlert = true
        }
    }
}
