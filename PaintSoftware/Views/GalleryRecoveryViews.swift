import SwiftUI

/// What the gallery says of a project or a version that does not open here, the same wherever it is met.
extension ProjectState {
    /// Nil for one that opens.
    var caption: String? {
        switch self {
        case .ready: return nil
        case .notAvailableYet: return "Not available yet"
        case .needsNewerApp: return "Needs a newer app version"
        case .damaged: return "Damaged"
        }
    }

    /// Why the project called `name` is left as it is; nil where it opens or is recovered instead.
    func explanation(of name: String) -> GalleryProblem? {
        switch self {
        case .ready, .damaged: return nil
        case .notAvailableYet:
            return GalleryProblem(title: "Not Available Yet",
                message: "“\(name)” can’t be read right now. If it is in iCloud Drive, it may still be "
                       + "downloading. Nothing in it has changed. Tap it again in a little while.")
        case .needsNewerApp:
            return GalleryProblem(title: "Needs a Newer Version of the App",
                message: "“\(name)” was saved by a newer version of the app, so this version can’t open it. "
                       + "Nothing in it has changed. Update the app to open it.")
        }
    }
}

/// What a gallery alert says: what did not happen, and why.
struct GalleryProblem {
    let title: String
    let message: String
}

extension View {
    func alert(_ problem: Binding<GalleryProblem?>) -> some View {
        alert(problem.wrappedValue?.title ?? "", isPresented: Binding(
            get: { problem.wrappedValue != nil }, set: { if !$0 { problem.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) { problem.wrappedValue = nil }
        } message: {
            Text(problem.wrappedValue?.message ?? "")
        }
    }
}

/// Per-project version history (see ProjectBackupManager): the last saved state is always kept as
/// `latest`, the first save of each editing session stashes the previous state, and every app update
/// snapshots the project beforehand. Those dated versions are thinned by age (`VersionRetention`) to
/// at most 44 — recent ones close together, older ones further apart, back about a month. Restoring
/// any entry moves the current live package to Trash (not a hard delete), so even a restore is
/// itself undoable.
struct ProjectVersionsView: View {
    let project: ProjectSummary
    var onRestored: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var backups: [ProjectBackupManager.ProjectBackup] = []
    @State private var problem: GalleryProblem?

    var body: some View {
        NavigationStack {
            List {
                if backups.isEmpty {
                    Text("No saved versions yet. Versions are kept automatically once the project has been saved.")
                        .foregroundColor(.gray)
                }
                ForEach(backups) { backup in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(backup.date, style: .date)
                                Text(backup.date, style: .time)
                            }
                            Text(backup.state.caption.map { "\(backup.label) — \($0.lowercased())" } ?? backup.label)
                                .font(.caption)
                                .foregroundColor(backup.isValid ? .gray : .yellow)
                        }
                        Spacer()
                        Button("Restore") {
                            if ProjectBackupManager.restoreBackup(at: backup.url, toProjectAt: project.url) {
                                onRestored()
                                dismiss()
                            } else {
                                problem = ProjectBackupManager.state(of: project.url).explanation(of: project.name)
                                    ?? GalleryProblem(title: "Couldn’t Restore",
                                        message: "This version could not be put back just now. “\(project.name)” has not changed.")
                            }
                        }
                        .disabled(!backup.isValid)
                        .accessibilityIdentifier("gallery.versionRestore.\(backup.id)")
                    }
                }
            }
            .navigationTitle("Versions — \(project.name)")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { backups = ProjectBackupManager.listBackups(forProjectAt: project.url) }
        .alert($problem)
    }
}

/// The Trash: projects deleted from the gallery (or replaced by a restore / auto-repaired after
/// corruption) are kept here for `ProjectBackupManager.trashRetentionInterval` (7 days) before
/// being permanently purged, and can be put back at any time until then.
///
/// **A restore goes back to the folder the project was deleted from** — TODO (36)'s last line. Two
/// things on screen carry that: each row says where it came from *before* the artist commits to
/// restoring, and a restore that could not land where it asked says so afterwards. Neither is
/// decoration — a restore that quietly went somewhere else is exactly the defect this closed.
struct RecentlyDeletedView: View {
    var onRestored: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var items: [ProjectBackupManager.TrashItem] = []
    /// What the last restore has to explain, if anything. Nil for the ordinary restore, which needs
    /// no words at all.
    @State private var notice: GalleryProblem?

    var body: some View {
        NavigationStack {
            List {
                if items.isEmpty {
                    Text("Nothing here. Deleted projects are kept for 7 days before being permanently removed.")
                        .foregroundColor(.gray)
                }
                ForEach(items) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.displayName)
                            HStack(spacing: 4) {
                                Text("Deleted")
                                Text(item.deletedAt, style: .date)
                                Text("·")
                                Text(ByteCountFormatter.string(fromByteCount: Int64(item.sizeBytes), countStyle: .file))
                            }
                            .font(.caption)
                            .foregroundColor(.gray)
                            // Where it will go back to, said before the artist decides to restore
                            // rather than after — the row is the only place they can see it.
                            Text("In \(item.originDisplay)")
                                .font(.caption)
                                .foregroundColor(.gray)
                                .lineLimit(1)
                                .truncationMode(.head)
                                .accessibilityIdentifier("gallery.trashOrigin.\(item.id)")
                        }
                        Spacer()
                        Button("Restore") {
                            // **The `else` is not defensive padding.** This button used to discard
                            // the result outright, so a restore the filesystem refused looked exactly
                            // like one that worked and then like a project that had vanished — the
                            // same shape as the discarded `Bool` this repo has a filed bug for.
                            if let restore = ProjectBackupManager.restoreFromTrash(item.url) {
                                onRestored()
                                reload()
                                notice = restore.notice.map { GalleryProblem(title: "Restored", message: $0) }
                            } else {
                                notice = GalleryProblem(
                                    title: "Couldn’t Restore",
                                    message: "“\(item.displayName)” could not be put back just now. "
                                           + "It is still here, complete, and still safe to try again.")
                            }
                        }
                        .accessibilityIdentifier("gallery.trashRestore.\(item.id)")
                    }
                }
            }
            .navigationTitle("Recently Deleted")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: reload)
        .alert($notice)
    }

    private func reload() {
        items = ProjectBackupManager.listTrash()
    }
}
