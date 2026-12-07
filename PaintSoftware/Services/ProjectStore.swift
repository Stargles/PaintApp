import Foundation
import UIKit
import SwiftUI
import os

struct ProjectSummary: Identifiable {
    let id: UUID
    let url: URL
    let name: String
    let modifiedAt: Date
    let thumbnail: UIImage?
    /// True when the package failed manifest decode or integrity validation (missing/truncated
    /// files). Such projects are *surfaced* in the gallery (with a recovery affordance) rather
    /// than silently dropped — see ProjectBackupManager.
    var isCorrupted: Bool = false
}

enum ProjectStore {
    static var projectsDirectory: URL {
        // Single source of truth for the Projects/Backups/Trash layout lives in
        // ProjectBackupManager so the two can never drift apart.
        ProjectBackupManager.projectsDirectory
    }

    static func listProjects() -> [ProjectSummary] {
        listProjects(in: projectsDirectory)
    }

    /// The projects **directly inside** one directory of the tree — TODO (36). Sub-folders are
    /// `listFolders`' business, so that the gallery draws one row of tiles per level rather than a
    /// flattened list in which two files called "Shot 1" are indistinguishable.
    static func listProjects(in directory: URL) -> [ProjectSummary] {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        return urls.compactMap { url -> ProjectSummary? in
            guard url.pathExtension == "paintproj" else { return nil }
            if let manifest = loadManifest(at: url), ProjectBackupManager.validateProject(at: url) {
                let thumbnail = UIImage(contentsOfFile: url.appendingPathComponent("thumbnail.png").path)
                return ProjectSummary(id: manifest.id, url: url, name: manifest.name, modifiedAt: manifest.modifiedAt, thumbnail: thumbnail)
            }
            // Damaged package (bad manifest or missing/truncated files): show it as damaged with a
            // recovery affordance instead of letting it vanish from the gallery.
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let modified = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
            return ProjectSummary(id: ProjectBackupManager.manifestID(at: url) ?? UUID(), url: url,
                                  name: url.deletingPathExtension().lastPathComponent,
                                  modifiedAt: modified, thumbnail: nil, isCorrupted: true)
        }
        .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    static func createNewProjectURL(name: String) -> URL {
        createNewProjectURL(name: name, in: projectsDirectory)
    }

    /// A free package name inside `directory`. The uniqueness is per-folder on purpose: two shots
    /// both called "Rough" in different scenes is the ordinary case once there are folders, and
    /// forcing "Rough 2" on the second would be the app renaming the artist's work for no reason.
    static func createNewProjectURL(name: String, in directory: URL) -> URL {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // **Sanitised, which it was not** — TODO (57). This trimmed and fell back to "Untitled" and
        // did nothing else, so a brand-new project titled `Boat/Race` was handed to
        // `appendingPathComponent("Boat/Race.paintproj")`, where the embedded separator silently made
        // a real subfolder `Boat/` and filed the project inside it — permanently, because a rename
        // never moves a project between folders. A 300-character or heavy-emoji title was equally
        // unbounded. See `ProjectPackageName.stem(forTitle:)`.
        let base = ProjectPackageName.stem(forTitle: name)
        var candidate = base
        var url = directory.appendingPathComponent("\(candidate).paintproj")
        var suffix = 2
        while FileManager.default.fileExists(atPath: url.path) {
            candidate = "\(base) \(suffix)"
            url = directory.appendingPathComponent("\(candidate).paintproj")
            suffix += 1
        }
        return url
    }

    // MARK: - Folders — TODO (36)

    /// One sub-folder of the project tree, as the gallery draws it.
    struct ProjectFolder: Identifiable, Equatable {
        let url: URL
        let name: String
        /// Projects anywhere beneath it, however deep. The count is what makes a folder tile mean
        /// something before you open it, and it is what the delete confirmation counts.
        let projectCount: Int
        var id: String { url.path }
    }

    /// The sub-folders of one directory, alphabetically.
    static func listFolders(in directory: URL) -> [ProjectFolder] {
        ProjectBackupManager.subfolders(of: directory).map {
            ProjectFolder(url: $0, name: $0.lastPathComponent,
                          projectCount: ProjectBackupManager.allProjectPackages(in: $0).count)
        }
    }

    /// Every folder in the tree, depth-first, each with how deep it sits — what a "move to…" picker
    /// needs to draw an indented list. The root is not included; callers offer it themselves.
    static func allFolders(under directory: URL? = nil, depth: Int = 0) -> [(folder: ProjectFolder, depth: Int)] {
        let root = directory ?? projectsDirectory
        var out: [(ProjectFolder, Int)] = []
        for folder in listFolders(in: root) {
            out.append((folder, depth))
            out.append(contentsOf: allFolders(under: folder.url, depth: depth + 1))
        }
        return out
    }

    enum FolderError: LocalizedError {
        case emptyName
        case nameTaken(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .emptyName: return "Give the folder a name."
            case .nameTaken(let name): return "There is already something called “\(name)” here."
            case .failed(let why): return why
            }
        }
    }

    /// Turns what the artist typed into something a filesystem will take, without silently accepting
    /// a different folder than they asked for. `/` and `:` are the two characters that would either
    /// create a nested path or be rewritten by the system, so they become spaces; a leading dot is
    /// dropped because a dot-folder is invisible to `subfolders` and the artist would never see it
    /// again.
    static func sanitizedFolderName(_ raw: String) -> String {
        var name = raw.replacingOccurrences(of: "/", with: " ")
                      .replacingOccurrences(of: ":", with: " ")
                      .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    static func createFolder(named raw: String, in directory: URL) throws -> URL {
        let name = sanitizedFolderName(raw)
        guard !name.isEmpty else { throw FolderError.emptyName }
        let url = directory.appendingPathComponent(name, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw FolderError.nameTaken(name) }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } catch {
            throw FolderError.failed(error.localizedDescription)
        }
        return url
    }

    /// The folder a New Folder tap makes: `Folder N`, `DefaultName`'s next number among the folders
    /// already in `directory`, so the name is never one that stands. The artist renames it where its
    /// tile is shown (`InlineNameField`) rather than being asked for a name first.
    @discardableResult
    static func createFolder(in directory: URL) throws -> URL {
        let siblings = ProjectBackupManager.subfolders(of: directory).map(\.lastPathComponent)
        return try createFolder(named: DefaultName.next(stem: "Folder", among: siblings), in: directory)
    }

    @discardableResult
    static func renameFolder(at url: URL, to raw: String) throws -> URL {
        let name = sanitizedFolderName(raw)
        guard !name.isEmpty else { throw FolderError.emptyName }
        let destination = url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        if destination.standardizedFileURL == url.standardizedFileURL { return url }
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw FolderError.nameTaken(name) }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            throw FolderError.failed(error.localizedDescription)
        }
        return destination
    }

    /// **Deleting a folder trashes the projects in it one by one, then removes the empty shell.** A film
    /// filed anywhere inside goes to Recently Deleted the same way (`FilmStore`), so the shell can empty;
    /// the count and the message are about projects, the artist's canvases.
    ///
    /// A refused move leaves its original package and folder available. Successful moves stay in
    /// Recently Deleted even if another move or the empty-shell removal refuses; the error reports
    /// how many projects actually moved. Unknown leftovers are preserved by kernel-only empty removal.
    @discardableResult
    static func deleteFolder(at url: URL) throws -> Int {
        try serializingPackageMutation {
            let packages: [URL]
            do {
                packages = try ProjectBackupManager.projectPackages(in: url)
                    + ProjectBackupManager.projectPackages(in: url, pathExtension: ProjectBackupManager.filmExtension)
            }
            catch {
                throw FolderError.failed("The folder could not be checked completely. No projects were moved.")
            }
            var moved = 0, refused = 0
            for package in packages {
                let isProject = package.pathExtension == ProjectBackupManager.projectExtension
                if ProjectBackupManager.moveToTrash(package, tag: "deleted") != nil { moved += isProject ? 1 : 0 }
                else { refused += 1 }
            }
            let summary = "Moved \(moved) project\(moved == 1 ? "" : "s") to Recently Deleted."
            guard refused == 0 else {
                throw FolderError.failed(summary + " \(refused) project\(refused == 1 ? "" : "s") could not be moved. The folder was kept.")
            }
            ProjectBackupManager.pruneEmptyFolders(under: url)
            let removed = url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return rmdir(path)
            }
            guard removed == 0 else {
                throw FolderError.failed(summary + " The folder still contains other items or could not be removed.")
            }
            return moved
        }
    }

    /// Moves a project into another folder of the tree, keeping its name unless that name is taken.
    /// Returns the new URL, or nil if the move failed — a package left exactly where it was.
    @discardableResult
    static func moveProject(at url: URL, into directory: URL) -> URL? {
        let projectID = ProjectBackupManager.manifestID(at: url)
        return serializingPackageMutation {
            let url = projectID.map {
                PackageRenameGate.currentLocation(of: url, projectID: $0)
            } ?? url
            let fm = FileManager.default
            guard url.deletingLastPathComponent().standardizedFileURL != directory.standardizedFileURL else { return url }
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let base = url.deletingPathExtension().lastPathComponent
            var destination = directory.appendingPathComponent("\(base).paintproj")
            var suffix = 2
            while fm.fileExists(atPath: destination.path) {
                destination = directory.appendingPathComponent("\(base) \(suffix).paintproj")
                suffix += 1
            }
            let title = destination.deletingPathExtension().lastPathComponent
            return ProjectPackageName.move(url, to: destination, retitling: title == base ? nil : title)
        }
    }

    /// "Delete" never destroys data: the package moves to Trash (auto-purged only after
    /// `ProjectBackupManager.trashRetentionInterval`), and its version history in Backups/
    /// survives until then too.
    static func delete(at url: URL) {
        _ = ProjectBackupManager.moveToTrash(url, tag: "deleted")
    }

    private static func loadManifest(at projectURL: URL) -> ProjectManifest? {
        do {
            let manifestURL = try ProjectPackageLayout.resolve("manifest.json", in: projectURL)
            return try JSONDecoder().decode(ProjectManifest.self, from: Data(contentsOf: manifestURL))
        } catch { return nil }
    }

    /// **Which imported tip files a saved package has to carry**, and it is two populations rather
    /// than one — BUGS.md's *"copied by the palette, not by what is drawn"*, fixed here.
    ///
    ///   * **The document's brush table** — every brush the ink in this file is actually made of. This
    ///     is the half that was missing. It was invisible while `addCustomBrush` only ever appended,
    ///     because the palette was then a superset of what any stroke could reference; BRUSH.md §2.10
    ///     ends that on purpose by minting a table entry per edit, so a document routinely holds
    ///     brushes no picker lists.
    ///   * **The palette** — every tool's selected preset and `customBrushes`, which `manifest.json`
    ///     persists in their own right (§8.1: the library and the table are different collections). A custom brush
    ///     the artist has imported but not yet drawn with is in no stroke's table and still has to
    ///     travel, or the picker comes back on another device pointing at a file that is not there.
    ///
    /// Neither subsumes the other, which is why this takes the union rather than choosing. What the
    /// two have in common is the *filter*, and that has one statement:
    /// `Brush.importedTextureFileNames` is empty for a built-in tip (it travels inside the binary)
    /// and for a round one (it is arithmetic), and since BRUSH.md §2.25 it answers for the brush's
    /// **paper** as well as its tip — a textured brush whose sheet did not travel is the same defect
    /// this method was written to close, one field along.
    private static func importedTextureFileNames(table: BrushTable, palette: [Brush]) -> Set<String> {
        palette.reduce(into: table.importedTextureFileNames) { $0.formUnion($1.importedTextureFileNames) }
    }

    /// Copies every imported stamp texture the given file names refer to out of the brush library
    /// (`BrushStorage.shared`) into this project's own `brushes/` folder, so a saved project is
    /// self-contained: its custom brushes still render correctly even if the library entry is later
    /// renamed/deleted, or the project is moved to another device. Best effort — a brush with no
    /// matching source file is silently skipped.
    ///
    /// **The library side goes through `BrushStorage` and the package side does not**, which is
    /// BRUSH.md §2.27's third requirement drawing exactly the line it means to: the package is this
    /// document's own folder and moves with the document, while the library is the thing that may
    /// one day be an external folder needing a security-scoped bracket around every read.
    private static func copyCustomBrushTexturesIntoProject(_ fileNames: Set<String>, projectURL: URL) throws {
        guard !fileNames.isEmpty else { return }
        let fm = FileManager.default
        try ProjectRecipeMetadata.validateTextureNames(fileNames, in: projectURL)
        let brushesDir = try ProjectPackageLayout.resolve("brushes", in: projectURL, isDirectory: true)
        try fm.createDirectory(at: brushesDir, withIntermediateDirectories: true)
        for fileName in fileNames {
            guard let data = BrushStorage.shared.read(fileName) else { continue }
            // `.atomic` rather than remove-then-copy: the same overwrite-if-re-saving, without a
            // window in which the package holds no file at all.
            try data.write(to: ProjectPackageLayout.resolve("brushes/\(fileName)", in: projectURL), options: .atomic)
        }
    }

    /// The inverse of the above, run on load: if a custom brush's texture file is missing from the
    /// brush library (project moved to another device, or the library entry was deleted since this
    /// project was last saved), restore it from this project's own `brushes/` copy so the brush
    /// still renders correctly. Same union as the save side, from the same one function, so the two
    /// cannot walk different populations again.
    private static func restoreCustomBrushTexturesFromProject(_ fileNames: Set<String>, projectURL: URL) throws {
        guard !fileNames.isEmpty else { return }
        try ProjectRecipeMetadata.validateTextureNames(fileNames, in: projectURL)
        for fileName in fileNames {
            guard !BrushStorage.shared.contains(fileName) else { continue }
            let source = try ProjectPackageLayout.resolve("brushes/\(fileName)", in: projectURL)
            guard let data = try? Data(contentsOf: source) else { continue }
            try? BrushStorage.shared.write(data, to: fileName)
        }
    }

    // MARK: - Saving

    /// Immutable values for the existing serialized package writer. Pixel tiers are stable source
    /// handles: freezing a document does not decode every cel or retain one UIImage per cel.
    private struct SaveSnapshot {
        struct CelContent {
            let id: UUID
            let startFrame: Int
            let frameCount: Int
            let rasterImage: RasterSource?
            let bakedImage: RasterSource?
            /// A `makeCopy()`, so the write owns it and live drawing can't mutate it underneath.
            let vector: VectorCanvas?
            /// The cel's interpolation recipe, if it is a derived cel. A value type all the way
            /// down, so unlike `vector` it needs no defensive copy.
            let interpolation: InterpolationRecipe?
            /// The cel's pose channels and any held baseline — KEYFRAMES.md §3.5. Value types all
            /// the way down, so like `interpolation` they need no defensive copy.
            let transformTracks: [String: TransformTrack]
            let pendingPoseBaselines: [String: PoseQuad]
            /// What the pixel tiers above were, by identity and version, at the moment they were
            /// read — `PackageLedger`'s half of the incremental save.
            let stamp: CelSaveStamp
        }

        struct LayerContent {
            let id: UUID
            let name: String
            /// Whether `name` is the artist's own (`Layer.hasCustomName`). Snapshotted so the save can
            /// write it: a name that survives a reload but comes back auto-nameable is the failure the
            /// flag exists to prevent, arriving one launch late.
            let hasCustomName: Bool
            let opacity: Double
            let isVisible: Bool
            let kind: LayerKind
            let parentFolderID: UUID?
            let blendMode: BlendMode
            let alphaMask: AlphaMask?
            /// A `.value` layer's grade — §4.4's effect mode. A value type, so unlike `vector` it
            /// needs no defensive copy to be safe to encode off main.
            let effect: Effect?
            /// `Layer.effectTracks` — KEYFRAMES.md stage 2's keyframe tracks on that grade. A value
            /// type all the way down, so like `effect` it needs no defensive copy to be safe to
            /// encode off main. Snapshotted whole and unconditionally; deciding whether to *write* a
            /// key is `writePackage`'s job one level down, for the reason `LayerManifest.effectTracks`
            /// gives.
            let effectTracks: [String: AnimationCurve]
            /// `Layer.channelTracks` and `Layer.channelBaselines` — TODO (21)'s second channel kind.
            /// Value types, snapshotted whole and unconditionally for `effectTracks`' reason; empty
            /// maps to absent in `writePackage`.
            let channelTracks: [String: AnimationCurve]
            let channelBaselines: [String: Double]
            /// `Layer.keyframeMarks` and `Layer.pendingBaselines` — §2.26's bare marks and the value
            /// each channel is holding between two of them. Value types, snapshotted whole and
            /// unconditionally for `effectTracks`' reason; empty maps to absent in `writePackage`.
            let keyframeMarks: [Int]
            let pendingBaselines: [String: Double]
            /// A `.value` layer's flat colour — §4.5's other mode. A value type, for `effect`'s
            /// reason. Both are snapshotted unconditionally: the mode is which one is *live*, and a
            /// layer in effect mode still carries the colour it will go back to (`Layer.valueFill`).
            let fill: ValueFill?
            let fillReferenceOverride: Bool?
            /// `Layer.transform` — §4.4's transformation layer, the third of the `.value` layer's
            /// three payloads. A value type all the way down (`PoseQuad` and `TransformTrack` both
            /// are), so like `effect` and `fill` it needs no defensive copy to be safe off main, and
            /// it is snapshotted unconditionally for the same reason they are.
            let transform: LayerPose?
            /// `Layer.scene3D` — the 3D layer's numbers (FIGURE_3D.md §3.2), a value type like `transform`.
            let scene3D: Scene3DLayer?
            /// `Layer.rotateSpeed` and `Layer.parallaxShare` — TRANSFORM_LAYER.md §5's two scalar
            /// rows. Plain values, snapshotted unconditionally; zero-to-absent for the speed is
            /// `writePackage`'s line, and the share is optional on both sides.
            let rotateSpeed: Double
            let parallaxShare: Double?
            /// §5.4's three shake amplitudes, the speed's twins: plain values, zero-to-absent on write.
            let shakeX: Double
            let shakeY: Double
            let shakeRotation: Double
            let cels: [CelContent]
        }

        let projectID: UUID
        let projectName: String
        let canvasSize: CGSize
        let canvasPadding: Double
        let isPaddingOnTop: Bool
        let fps: Int
        let backgroundColor: CodableColor
        let isBackgroundVisible: Bool
        let customBrushes: [Brush]
        let folders: [FolderManifest]
        let viewPresets: [ViewPresetManifest]
        let animationGroups: [AnimationGroup]
        let interpolationGuides: [InterpolationGuide]
        /// The sound rows, and where each file they name is now — the live package's `audio/` or an import's
        /// staged copy. `writePackage` copies every one into the staged package's `audio/` (FILM_AND_SOUND.md §2.6).
        let soundTracks: [SoundTrack]
        let soundFiles: [SoundAssetID: URL]
        let editorState: EditorStateManifest
        let layers: [LayerContent]
        /// The gallery tile's composite, **as a recipe rather than as pixels**. Minting it reads the
        /// live model and so belongs here on the main actor; resolving it is pure (RENDER.md §3.2)
        /// and happens on `saveQueue` in `writePackage`, because an autosave runs while the artist
        /// is working and a tile-sized composite of every visible layer is the one part of this
        /// snapshot that was not a handful of pointer reads.
        let thumbnailRecipe: FrameRecipe?
        /// The baked frames this save keeps for the next launch (`KeptBakes`), frozen with the scene;
        /// nil unless the artist asked for kept frames.
        let keptBakes: KeptBakeSnapshot?
        /// What this save writes of the shot's preview (`ShotPreviews`), frozen with the scene; nil when the
        /// artist turned Keep Baked Frames off or nothing was baked.
        let previews: ShotPreviewSnapshot?

        /// The box the gallery tile fits into — the composite's size hint *and* the renderer's
        /// target, deliberately one constant so the two cannot drift apart. Named rather than
        /// written twice because the whole point of the size hint is that the composite and the tile
        /// agree; two literals is exactly how they would stop agreeing.
        static let thumbnailBounds = CGSize(width: 320, height: 320)

        /// The save entry settles completed edits first. This freeze then shares immutable pixel
        /// version handles and vector display lists, with no image resolution or encoding on the
        /// artist's thread. Dirty versions are checkpointed serially by the existing writer before
        /// its parallel compressed-file clones. `SaveProfile.snapshotSeconds` measures this freeze.
        @MainActor
        init(_ canvasManager: CanvasManager) {
            projectID = canvasManager.projectID
            projectName = canvasManager.projectName
            canvasSize = canvasManager.canvasSize ?? .zero
            canvasPadding = Double(canvasManager.canvasPadding)
            isPaddingOnTop = canvasManager.isPaddingOnTop
            fps = canvasManager.fps
            backgroundColor = canvasManager.canvasBackgroundColor.codable
            isBackgroundVisible = canvasManager.isCanvasBackgroundVisible
            customBrushes = canvasManager.customBrushes
            folders = canvasManager.folders.map { folder in
                FolderManifest(id: folder.id, name: folder.name, hasCustomName: folder.hasCustomName,
                               isExpanded: folder.isExpanded,
                               isVisible: folder.isVisible, parentFolderID: folder.parentFolderID,
                               opacity: folder.opacity, blendMode: folder.blendMode,
                               isIsolated: folder.isIsolated, alphaMask: folder.alphaMask,
                               compositorRole: folder.compositorRole, effect: folder.effect,
                               // Empty maps to absent — §3.5's field-presence versioning, and the same
                               // line `writePackage` applies to `LayerManifest.effectTracks` one level
                               // down. It is here rather than there only because a folder is already a
                               // `FolderManifest` by the time the snapshot exists, while a layer is
                               // still a `LayerContent`; the rule is one rule.
                               effectTracks: folder.effectTracks.isEmpty ? nil : folder.effectTracks,
                               // The same empty-to-absent line on TODO (21)'s channel kind.
                               channelTracks: folder.channelTracks.isEmpty ? nil : folder.channelTracks,
                               channelBaselines: folder.channelBaselines.isEmpty ? nil : folder.channelBaselines,
                               keyframeMarks: folder.keyframeMarks.isEmpty ? nil : folder.keyframeMarks,
                               pendingBaselines: folder.pendingBaselines.isEmpty ? nil : folder.pendingBaselines,
                               // TRANSFORM_LAYER.md §5.2's share, optional on both sides.
                               parallaxShare: folder.parallaxShare)
            }
            viewPresets = canvasManager.viewPresets.map { preset in
                var vis: [String: Bool] = [:]
                for (key, value) in preset.layerVisibility { vis[key.uuidString] = value }
                var folderVis: [String: Bool] = [:]
                for (key, value) in preset.folderVisibility { folderVis[key.uuidString] = value }
                return ViewPresetManifest(id: preset.id, name: preset.name, layerVisibility: vis, folderVisibility: folderVis)
            }
            animationGroups = canvasManager.animationGroups
            interpolationGuides = canvasManager.interpolationGuides
            soundTracks = canvasManager.soundTracks
            soundFiles = canvasManager.soundFilesForSave()
            editorState = canvasManager.editorState
            let canvasSize = self.canvasSize
            layers = canvasManager.layers.map { layer in
                LayerContent(id: layer.id, name: layer.name, hasCustomName: layer.hasCustomName,
                             opacity: layer.opacity,
                             isVisible: layer.isVisible, kind: layer.kind,
                             parentFolderID: layer.parentFolderID, blendMode: layer.blendMode,
                             alphaMask: layer.alphaMask, effect: layer.effect,
                             effectTracks: layer.effectTracks,
                             channelTracks: layer.channelTracks,
                             channelBaselines: layer.channelBaselines,
                             keyframeMarks: layer.keyframeMarks,
                             pendingBaselines: layer.pendingBaselines,
                             fill: layer.fill,
                             fillReferenceOverride: layer.fillReferenceOverride,
                             transform: layer.transform,
                             scene3D: layer.scene3D,
                             rotateSpeed: layer.rotateSpeed,
                             parallaxShare: layer.parallaxShare,
                             shakeX: layer.shakeX, shakeY: layer.shakeY, shakeRotation: layer.shakeRotation,
                             cels: layer.cels.map { cel in
                    let hasRaster = cel.raster.hasContent
                    return CelContent(id: cel.id, startFrame: cel.startFrame, frameCount: cel.frameCount,
                                      rasterImage: cel.raster.snapshot(),
                                      bakedImage: cel.bakedImage,
                                      vector: cel.vector?.makeCopy(),
                                      interpolation: cel.interpolation,
                                      transformTracks: cel.transformTracks,
                                      pendingPoseBaselines: cel.pendingPoseBaselines,
                                      stamp: CelSaveStamp(cel, hasRaster: hasRaster, canvasSize: canvasSize))
                })
            }

            // The composited stack of every visible layer (not just the bottom-most one) at the
            // current frame, downscaled for the gallery tile.
            //
            // `includeBackground: true` — fixed 2026-08-27 (EFFECT_BACKDROP.md §5.3). Before, this
            // thumbnail was always transparent-backed, which was a real defect: the gallery draws
            // tiles on black, so a default white document showed black around its artwork. Now that
            // the canvas paper is a real, addressable background input (§1) rather than a `UIView`
            // painted behind the composite, `makeRenderRequest` can hand it to `Compositor` the same
            // way a live canvas already does, and the tile reads with the paper as the artist sees it.
            // Not a migration: existing tiles keep their old transparent look until that project is
            // next saved, so the gallery reads as mixed for a while — an eager regeneration pass was
            // ruled out (cost measured at 17% of a resize) and nothing here adds one back.
            // **The composite is sized to the tile it becomes, which it was not until 2026-08-20.**
            // It used to render the whole canvas — 2,097,152 pixels at the owner's 2048×1024 to fill
            // the 51,200 a 320-wide tile actually occupies, and 16.8M at 4096² — on the main actor,
            // inside every save. `RenderSizing.fitting` takes the same box `ThumbnailRenderer` fits
            // into, so the composite's aspect and the tile's come from one rule rather than two.
            // The renderer's downscale is then very nearly the identity and is kept: it is what makes
            // this correct for a canvas whose aspect the budget clamp did move, and it costs a copy
            // of a tile-sized image.
            // **A recipe composited chunk-wise, since RENDER.md stage 3.** The tile is small enough
            // that the plan is one chunk on any device; what moves is that there is one way for a
            // whole frame to become an image (§2.15) rather than a second path beside it — and, since
            // the autosave, that the resolving happens on `saveQueue` (see `thumbnailRecipe`).
            thumbnailRecipe = canvasManager.makeFrameRecipe(atFrame: canvasManager.currentFrame,
                                                            includeBackground: true,
                                                            sizing: .fitting(Self.thumbnailBounds))
            keptBakes = canvasManager.keptBakeSnapshot()
            previews = canvasManager.shotPreviewSnapshot()
        }

        /// The gallery tile, resolved from `thumbnailRecipe` — pure, and called on `saveQueue`.
        func renderThumbnail() -> UIImage? {
            guard let composited = thumbnailRecipe?.composite() else { return nil }
            return ThumbnailRenderer.render(UIImage(cgImage: composited, scale: 1, orientation: .up),
                                            canvasSize: canvasSize, thumbnailSize: Self.thumbnailBounds)
        }
    }

    /// What one cel's **pixel tiers** were when a snapshot read them — the raster texture, the
    /// vector display list, the fill and baked images — by object identity and version.
    ///
    /// **This is the dirty check PERFORMANCE.md §5 says must fail closed, and every field is shaped
    /// by that.** Identity is a *weak* reference compared with `===`, never an `ObjectIdentifier`: an
    /// address can be reused by a new texture the moment the old one is freed, and a stamp that
    /// matched such a texture would clone last save's pixels over this save's. A zeroing weak
    /// reference cannot be matched by anything but the object it was taken from. Versions are the
    /// same counters `LayerContentVersion` keys every in-memory cache on (`RasterLayerTexture.version`,
    /// `VectorCanvas.version` — not `documentVersion`, so a stream's newest picture is written too).
    /// `hasRaster` and `canvasSize` are folded in for the two ways a texture's *bytes* can change
    /// without its identity: a blank tier acquiring a bitmap, and the sample origin the vector
    /// encoder quantises about (`writeCel`'s `sampleOrigin`).
    ///
    /// The value tiers — the interpolation recipe and the pose channels — are deliberately **not**
    /// here: `writeCel` re-encodes them on every save, because a recipe is not `Equatable` and a JSON
    /// encode off the main thread is nothing beside the PNG encodes this stamp exists to skip.
    struct CelSaveStamp {
        private weak var raster: RasterLayerTexture?
        private let rasterVersion: Int
        private let hasRaster: Bool
        private weak var vector: VectorCanvas?
        private let hasVector: Bool
        private let vectorVersion: Int
        private weak var bakedImage: RasterSource?
        private let hasBakedImage: Bool
        private let canvasSize: CGSize

        @MainActor
        init(_ cel: Cel, hasRaster: Bool, canvasSize: CGSize) {
            raster = cel.raster
            rasterVersion = cel.raster.version
            self.hasRaster = hasRaster
            vector = cel.vector
            hasVector = cel.vector != nil
            vectorVersion = cel.vector?.version ?? -1
            bakedImage = cel.bakedImage
            hasBakedImage = cel.bakedImage != nil
            self.canvasSize = canvasSize
        }

        /// True only when every tier is the **same object** at the **same version** on both sides —
        /// a tier that has been freed on either side answers false, which is the direction that
        /// re-encodes rather than the one that clones.
        func matches(_ other: CelSaveStamp) -> Bool {
            func same<T: AnyObject>(_ a: T?, _ b: T?, present: Bool, otherPresent: Bool) -> Bool {
                guard present == otherPresent else { return false }
                guard present else { return true }
                guard let a, let b else { return false }
                return a === b
            }
            return same(raster, other.raster, present: true, otherPresent: true)
                && rasterVersion == other.rasterVersion
                && hasRaster == other.hasRaster
                && same(vector, other.vector, present: hasVector, otherPresent: other.hasVector)
                && vectorVersion == other.vectorVersion
                && same(bakedImage, other.bakedImage, present: hasBakedImage, otherPresent: other.hasBakedImage)
                && canvasSize == other.canvasSize
        }
    }

    /// **What the live package on disk holds for each cel, as written by this document's own
    /// saves** — the memo PERFORMANCE.md item 15 retired for the gallery exit and the autosave
    /// brought back, because a save every thirty seconds cannot re-encode fifty PNGs each time.
    ///
    /// One per open document (`CanvasManager.packageLedger`), so its lifetime *is* the editing
    /// session: a document reopened is a new ledger, and its first save is a full write. Written only
    /// on `saveQueue`, only after a `.liveProject` save has **landed**, and read only on `saveQueue`
    /// — so an entry describes a file that exists in the package at `landedAt`, byte for byte what
    /// the stamp names. `writeCel` clones those files into the next stage instead of re-encoding
    /// them; anything that does not line up — a stamp that differs, a file that will not clone, a
    /// package that moved — falls through to the encode. **Emptied on every save that does not
    /// land**, so the next one starts from nothing rather than from a guess.
    ///
    /// The clone is `clonefile(2)`: on APFS a reused cel costs one directory entry and no bytes,
    /// which is also what keeps the rolling backup slot cheap (see `writeAtomically`).
    final class PackageLedger: @unchecked Sendable {
        struct Entry {
            let stamp: CelSaveStamp
            /// The manifest as the pixel tiers were written — the value-tier file names in it are
            /// stale by construction and `writeCel` overwrites them.
            let manifest: CelManifest
            /// Package-relative paths of every file the pixel tiers wrote, `writePath` spelling.
            let files: [String]
        }

        private let lock = NSLock()
        private var entries: [UUID: Entry] = [:]
        private var landed: URL?

        /// Where the package this ledger describes was last written, or nil before the first save
        /// of the session lands.
        var landedAt: URL? {
            lock.lock(); defer { lock.unlock() }
            return landed
        }

        func entry(for celID: UUID) -> Entry? {
            lock.lock(); defer { lock.unlock() }
            return entries[celID]
        }

        /// Replaces the whole ledger with what the save that just landed at `url` wrote.
        func record(_ entries: [UUID: Entry], landedAt url: URL) {
            lock.lock(); defer { lock.unlock() }
            self.entries = entries
            landed = url
        }

        func clear() {
            lock.lock(); defer { lock.unlock() }
            entries = [:]
            landed = nil
        }
    }

    /// Serialises the encode-and-write half of every save. While that ran synchronously on the main
    /// actor, two saves could not interleave; now that it runs off main, this queue is what preserves
    /// that. Two overlapping saves — an autosave from `scenePhase` racing the user leaving the editor
    /// — must not interleave their stage/validate/stash/rename steps, or one could rename its package
    /// into place while the other is stashing what it believes is the live one.
    private static let saveQueueKey = DispatchSpecificKey<Bool>()
    private static let saveQueue: DispatchQueue = {
        let queue = DispatchQueue(label: "com.paintapp.ProjectStore.save", qos: .userInitiated)
        queue.setSpecific(key: saveQueueKey, value: true)
        return queue
    }()

    /// Explicit gallery moves wait behind pending saves. Nested naming helpers stay on this queue;
    /// they never wait for a main-actor save completion, which would deadlock the gallery action.
    static func serializingPackageMutation<T>(_ body: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: saveQueueKey) == true { return try body() }
        return try saveQueue.sync(execute: body)
    }

    static var isPerformingPackageMutation: Bool { DispatchQueue.getSpecific(key: saveQueueKey) == true }

    /// Eviction workers cannot synchronously wait for a queue that may be awaiting their render.
    /// At most one checkpoint per source version is queued, with its pixels/workspace still charged.
    static func enqueueRasterCheckpoint(_ body: @escaping () -> Void) { saveQueue.async(execute: body) }

    /// STREAM.md §6: a stream's last picture is saved as JPEG at this quality.
    static let streamLastFrameJPEGQuality: CGFloat = 0.9

    /// What one `save(_:to:)` actually spent, split into the phases PERFORMANCE.md §2 item 3 names.
    ///
    /// **This exists because "leaving to the gallery takes ~3 s" had never been measured at any
    /// resolution.** §1 says the wait is not the thumbnail but the whole-document PNG re-encode that
    /// navigation gates on, and that its cost scales with cel count rather than with canvas area —
    /// a claim nothing had tested. `LoadProfile` is the counterpart on the way in, and this is
    /// deliberately the same shape: a handful of `CFAbsoluteTimeGetCurrent()` reads, plus counts.
    ///
    /// **`celCount` and `pngsEncoded` travel with the timings deliberately, and they are the more
    /// durable half.** "How many cels did this save re-encode" survives a machine change, a contended
    /// run and a Debug/Release swap in a way a millisecond does not — the same reasoning
    /// `LoadProfile.thumbnailRegenerations` records one subsystem over. A save that stopped
    /// re-encoding unchanged cels would show up here as a count, whatever the clock said.
    struct SaveProfile: Equatable {
        var layerCount: Int
        var celCount: Int
        /// `SaveSnapshot.init` on the main actor. **The only part of a save that blocks the artist's
        /// thread** — everything below runs on `saveQueue` — so it and `totalSeconds` answer two
        /// different questions: what froze, and what the gallery waited for.
        var snapshotSeconds: Double
        /// Every `pngData()` and `JSONEncoder.encode` in the per-cel walk, **summed across whatever
        /// threads ran them**. Against `celWalkSeconds` below, the sum over the wall clock is the
        /// fan-out's speedup, which is why it is a sum rather than an elapsed time.
        var encodeSeconds: Double
        /// Every `Data.write(to:)` in the per-cel walk, summed the same way.
        var writeSeconds: Double
        /// Wall clock of the per-cel walk itself — the phase `encodeSeconds`/`writeSeconds` are the
        /// summed contents of.
        var celWalkSeconds: Double
        /// `writePackage` end to end: the per-cel walk, the custom-brush copy, the manifest, the
        /// thumbnail PNG.
        var packageSeconds: Double
        /// `writeAtomically` minus `writePackage` — validate, stash, rename, refresh, prune. The
        /// atomic-save machinery, kept separate because it is O(cel count) in *file opens* while the
        /// walk above is O(cel count) in pixels, and the two would otherwise be one number.
        var swapSeconds: Double
        /// `save` being called to the package being on disk. What `ContentView.returnToGallery`
        /// waits on before it shows the gallery.
        var totalSeconds: Double
        /// PNG encodes attempted for dirty immutable tiers and placed vector images. Unchanged
        /// protected raster/baked resources are cloned and do not contribute to this count.
        var pngsEncoded: Int
        /// Unchanged PNG resources cloned without running an encoder, including the first save
        /// after reopening a document. A newly checkpointed source is counted as encoded instead.
        var pngsReused: Int
        var bytesWritten: Int
        /// Whether the encode-and-write half ran on the main thread. False is what `saveQueue` is
        /// *for*, and this is the flag that would notice if it silently stopped being true — the
        /// same role `LoadProfile.decodedOnMainThread` plays on the way in.
        var encodedOnMainThread: Bool
        /// How many distinct threads the per-cel walk ran on. **An integer about the fan-out rather
        /// than a millisecond about a machine**: 1 is a serial walk and >1 is a spread one, and no
        /// amount of host load changes which.
        var encodeThreads: Int

        /// Milliseconds per cel — the figure that scales to a document of another size, and the one
        /// worth quoting. The loop bound is the cel tree, so this is what makes a 32-cel reading say
        /// something about the artist's hundred-cel project.
        var millisecondsPerCel: Double { celCount > 0 ? totalSeconds * 1000 / Double(celCount) : 0 }

        /// The per-cel walk's share of the whole save, 0...1. If this is not most of it, the
        /// re-encode is not the story and §1's ranking is wrong.
        var celWalkShare: Double { totalSeconds > 0 ? celWalkSeconds / totalSeconds : 0 }
    }

    /// Accumulates what one `writePackage` spent, across however many threads run it.
    ///
    /// A lock-guarded class rather than `inout` counters because the per-cel walk is spread over
    /// cores: several workers add to the same sums at once, and one uncontended lock acquisition per
    /// cel is nothing beside the PNG encode it is measuring.
    private final class WriteTally: @unchecked Sendable {
        private let lock = NSLock()
        private var encode = 0.0
        private var write = 0.0
        private var encoded = 0
        private var reused = 0
        private var bytes = 0
        private var contentWriteFailed = false
        private var threads = Set<ObjectIdentifier>()

        func record(encodeSeconds: Double, writeSeconds: Double,
                    pngsEncoded: Int, pngsReused: Int, bytesWritten: Int, contentWriteFailed: Bool) {
            lock.lock()
            encode += encodeSeconds
            write += writeSeconds
            encoded += pngsEncoded
            reused += pngsReused
            bytes += bytesWritten
            self.contentWriteFailed = self.contentWriteFailed || contentWriteFailed
            threads.insert(ObjectIdentifier(Thread.current))
            lock.unlock()
        }

        var totals: (encode: Double, write: Double, encoded: Int, reused: Int, bytes: Int, threads: Int, contentWriteFailed: Bool) {
            lock.lock()
            defer { lock.unlock() }
            return (encode, write, encoded, reused, bytes, threads.count, contentWriteFailed)
        }
    }

    /// Where the most recent save's profile lives.
    ///
    /// A box rather than a plain static because this one is written from `saveQueue` — `lastLoadProfile`
    /// can be `@MainActor` since a load ends on the main actor and a save does not. Read by
    /// `PerfBaselineTests` and `ProjectSaveLogicTests`; nothing in the app reads it, and nothing
    /// branches on it.
    private final class SaveProfileBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: SaveProfile?
        var value: SaveProfile? {
            get { lock.lock(); defer { lock.unlock() }; return stored }
            set { lock.lock(); stored = newValue; lock.unlock() }
        }
    }
    private static let saveProfileBox = SaveProfileBox()
    static var lastSaveProfile: SaveProfile? { saveProfileBox.value }

    /// Saves atomically: the new package is fully written and validated at a temp path before the
    /// live package is touched, the live package is stashed as a backup (never destroyed), and the
    /// swap is a same-volume rename — so a crash/kill at ANY point leaves either the complete old
    /// package or the complete new one, plus restore points in Backups/ either way.
    ///
    /// Only the `SaveSnapshot` read is synchronous on the main actor; the PNG encoding, the JSON
    /// encoding and every file operation happen on `saveQueue`. Doing all of it on main blocked the
    /// UI for multiple seconds on a multi-layer, multi-cel project.
    ///
    /// `completion` runs on the main actor with the actual landed package URL, or nil when the
    /// attempt failed or could not safely snapshot. A successful version-slot write returns that
    /// slot's URL; it does not change the live project's address. Callers may stop waiting for any
    /// outcome, but may leave the editor only after a package actually landed.
    /// `intent` defaults to `.artist` because that is the direction it is safe to be wrong in. A new
    /// call site that forgets it gets the visible behaviour — a banner the artist can answer — rather
    /// than the quiet one, where the project file is left alone and the work goes to a version slot
    /// nobody was told about. The two real call sites in `ContentView` both pass it explicitly.
    ///
    /// The return value describes admission and destination, not success. `.ask` starts no attempt
    /// and calls no completion: the artist has not finished answering yet.
    @MainActor
    @discardableResult
    static func save(_ canvasManager: CanvasManager, to url: URL,
                     intent: SaveIntent = .artist,
                     completion: (@MainActor (URL?) -> Void)? = nil) -> SaveDecision {
        let decision = SaveDamageGate.decide(damage: canvasManager.loadDamage,
                                             answered: canvasManager.damagedSaveAnswered,
                                             intent: intent)
        guard decision != .ask else { return .ask }
        guard canvasManager.settleInteractiveState() else {
            completion?(nil)
            return .refused
        }

        // The clock starts here rather than on `saveQueue`, because the question this instrument
        // exists to answer — "how long does leaving to the gallery take" — is about the wait
        // `returnToGallery` imposes, and the snapshot below is part of that wait *and* the only part
        // of it that is on the artist's own thread. See `SaveProfile`.
        let saveStarted = CFAbsoluteTimeGetCurrent()
        let snapshot = SaveSnapshot(canvasManager)
        let snapshotSeconds = CFAbsoluteTimeGetCurrent() - saveStarted
        let ledger = canvasManager.packageLedger

        // A save is usually triggered by the app being backgrounded (see ContentView's scenePhase
        // handler). While it ran on main, iOS's "finish what you were doing" window covered it; work
        // dispatched to a background queue has to ask for that time explicitly or the process can be
        // suspended mid-write. The staged-then-renamed design means a suspended save loses the new
        // package rather than damaging the old one, but losing the user's last edits is still worth
        // avoiding. `.invalid` (assertion refused) is handled rather than assumed away.
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "ProjectStore.save")
        // **The artist has this package open** — TODO (57) part 2. Registered here rather than in
        // `writeAtomically` so it is on the main actor and ordered against the artist's own actions,
        // and it is what stops the launch pass renaming a package out from under a save in flight.
        PackageRenameGate.noteOpen(url)

        saveQueue.async {
            let landed = writeAtomically(snapshot, to: url,
                            destination: decision == .writeAside ? .versionSlot : .liveProject,
                            ledger: ledger,
                            startedAt: saveStarted, snapshotSeconds: snapshotSeconds)
            Task { @MainActor in
                // **Before reporting the landed URL** — TODO (57) part 2. A save
                // that renamed the package to follow its title has left `canvasManager.projectURL`
                // naming a directory that no longer exists; the next save would then stage beside the
                // new name and swap into the *old* one, resurrecting an orphan. `.versionSlot` is
                // excluded because its landing is a backup slot, not the project.
                //
                // **Compared against the URL this call was given, not the one it wrote to**, which is
                // what makes this the repair as well as the update: a save whose target
                // `writeAtomically` had to forward off a stale address lands somewhere the caller
                // never named, and this is where the caller is told.
                if let landed, landed != url, decision != .writeAside {
                    canvasManager.projectURL = landed
                }
                // A render of this shot's preview from before this save is stale now (`ShotPreviewRenderer`).
                if let landed, decision != .writeAside { ShotPreviewRenderer.shared.shotChanged(landed) }
                completion?(landed)
                if backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                }
            }
        }
        return decision
    }

    /// Where a save lands.
    ///
    /// **The whole difference is what else the write is allowed to touch**, which is why it is one
    /// enum rather than two entry points: a version slot is written by exactly the same stage,
    /// validate, rename sequence, and only the three steps that reach *outside* the destination —
    /// stashing the live package, refreshing `latest`, and putting the stash back if the swap fails —
    /// are conditional on it. Duplicating the sequence to omit three lines would put the atomic-save
    /// guarantee in two places, and session 34's comment on `writeAtomically` is explicit that its
    /// step order must not be rearranged.
    private enum WriteDestination {
        /// The project package itself: the ordinary save.
        case liveProject
        /// A fresh slot in the project's version history, leaving the project package untouched. See
        /// `SaveDamageGate` for when and `ProjectBackupManager.unsavedChangesSlotURL` for where.
        case versionSlot
    }

    /// The staged-write-then-atomic-swap half of `save`, run off the main thread on `saveQueue` and
    /// working purely from `snapshot`.
    ///
    /// The step order here **is** the atomic-save guarantee built in session 34 and must not be
    /// rearranged: write the whole package to a temp path, validate it, stash the live package as a
    /// restore point rather than deleting it, then swap by same-volume rename. Moving this off the
    /// main thread changes which thread executes the steps, not their order or their all-or-nothing
    /// character — a crash or kill at any point still leaves either the complete old package or the
    /// complete new one on disk, never a partial one.
    ///
    /// Returns **the URL the package actually landed at**, or nil if it did not land. It used to
    /// return `Bool`; the three `nil`s below used to be bare `return`s — the save silently did
    /// nothing and `save`'s completion ran regardless, which is ARCHITECTURE_REVIEW.md finding 3.
    /// The URL is TODO (57) part 2: a save may now rename the package to follow its title, and
    /// `CanvasManager.projectURL` has to learn where it went in the same stroke (see `save`).
    @discardableResult
    private static func writeAtomically(_ snapshot: SaveSnapshot, to url: URL,
                                        destination: WriteDestination = .liveProject,
                                        ledger: PackageLedger,
                                        startedAt saveStarted: CFAbsoluteTime,
                                        snapshotSeconds: Double) -> URL? {
        let fm = FileManager.default
        // **Where the package actually is, not where the caller last saw it** — TODO (57) part 2, and
        // it is the first line of the function because every other line below reads `url`.
        //
        // `ContentView.saveIfNeeded` reads `canvasManager.projectURL` on the main actor and hands it
        // here; the property is corrected from inside a save's own `Task { @MainActor }` completion,
        // which cannot have run for a save queued in the same turn. So two saves arrive carrying the
        // same pre-rename URL — a scene-phase save and `returnToGallery`'s, say — and MEASURED
        // 2026-09-09, before this line existed, the second one forked the project: `loadManifest`
        // found nothing at the vacated address, `titleChanged` came out false rather than true (`nil
        // == true`), the rename branch was skipped entirely, and `commitSwap` rebuilt a whole valid
        // package under the old name with the artist's *newer* edits in it — invisible beside the
        // one the gallery shows.
        //
        // Resolved **here, on `saveQueue`**, rather than where the save is issued: the queue is
        // serial, so this line runs after any earlier save's rename has finished. The same question
        // asked on the main actor would be asked before that rename and would answer the stale
        // address, which is why narrowing the window was never the fix.
        let url = PackageRenameGate.currentLocation(of: url, projectID: snapshot.projectID)
        // Minted here rather than by the caller so it is chosen on `saveQueue` — it lists a directory
        // to pick a free name, and the caller is the artist's own thread.
        let stagedTarget: URL
        switch destination {
        case .liveProject: stagedTarget = url
        case .versionSlot: stagedTarget = ProjectBackupManager.unsavedChangesSlotURL(projectURL: url,
                                                                                     projectID: snapshot.projectID)
        }
        // **Did the title change in *this* save?** — TODO (57) part 2, the narrow trigger, and it is
        // narrow on purpose. The owner's complaint is exactly "the folder does not change when the
        // project name is changed", so the event to catch is the change: the name in the package's
        // own on-disk manifest against the name in the snapshot. A first save has no on-disk manifest
        // and needs no rename (the name was just minted from the title by `createNewProjectURL`), and
        // a save that did not retitle anything renames nothing — which is also what keeps this out of
        // the forty-odd existing tests that save a manager titled "Untitled" to a URL called
        // `Damaged.paintproj` and then read that path back.
        //
        // The *broad* question — "is the stem an acceptable rendering of the title today?" — belongs
        // to the launch pass, which has to ask it because a project retitled under an older build has
        // no change event left to catch. See `ProjectPackageLayout.tidy` step 3.
        let titleChanged = destination == .liveProject
            && loadManifest(at: url).map { $0.name != snapshot.projectName } == true
        // Read here rather than inside the walk, for `decodeCels`' reason one direction over: the
        // walk may recruit its caller as a worker, so asking inside an iteration would sometimes
        // answer for a pool thread, and the question is about the caller.
        let startedOnMainThread = Thread.isMainThread
        let tally = WriteTally()

        // Stage the new package beside the live one — **beside**, meaning in the target's own
        // directory rather than at the top of `Projects/`, since TODO (36) let a project live in a
        // sub-folder. The swap below is a rename, and a rename is only cheap and atomic within one
        // directory; staging at the root and renaming into `Projects/Scene 3/` would still work on
        // one volume but stops being a guarantee the moment it is not.
        // A (57) rename never leaves the package's own parent directory, so staging beside `url` is
        // still staging beside wherever the swap will aim.
        let stageURL = stagedTarget.deletingLastPathComponent()
            .appendingPathComponent(".saving-\(UUID().uuidString)", isDirectory: true)
        try? fm.removeItem(at: stageURL)
        // **Reuse only out of the package this document's own saves landed, and only into the
        // live project** — `PackageLedger`. A ledger whose `landedAt` is not the address resolved
        // above describes a package something else has moved, and a version slot is written
        // whole because nothing ever records one.
        let reuse: (ledger: PackageLedger, package: URL)? =
            destination == .liveProject && ledger.landedAt == url ? (ledger, url) : nil
        let stash: ProjectBackupManager.SaveStash = ledger.landedAt == nil ? .sessionStart : .rolling
        let packageStarted = CFAbsoluteTimeGetCurrent()
        let packageResult: (celWalkSeconds: Double, ledgerEntries: [UUID: PackageLedger.Entry])
        do { packageResult = try writePackage(snapshot, to: stageURL, tally: tally, reuse: reuse) }
        catch {
            tally.record(encodeSeconds: 0, writeSeconds: 0, pngsEncoded: 0, pngsReused: 0,
                         bytesWritten: 0, contentWriteFailed: true)
            log.error("Package content refused: \(String(describing: error), privacy: .public)")
            packageResult = (0, [:])
        }
        let (celWalkSeconds, ledgerEntries) = packageResult
        let packageEnded = CFAbsoluteTimeGetCurrent()

        // Published on every exit, including the three failure returns below: a save that bailed on a
        // failed validate still spent its encode, and a profile that only ever describes the happy
        // path would quietly under-report exactly the runs worth looking at.
        defer {
            let finished = CFAbsoluteTimeGetCurrent()
            let totals = tally.totals
            saveProfileBox.value = SaveProfile(
                layerCount: snapshot.layers.count,
                celCount: snapshot.layers.reduce(0) { $0 + $1.cels.count },
                snapshotSeconds: snapshotSeconds,
                encodeSeconds: totals.encode,
                writeSeconds: totals.write,
                celWalkSeconds: celWalkSeconds,
                packageSeconds: packageEnded - packageStarted,
                swapSeconds: finished - packageEnded,
                totalSeconds: finished - saveStarted,
                pngsEncoded: totals.encoded,
                pngsReused: totals.reused,
                bytesWritten: totals.bytes,
                encodedOnMainThread: startedOnMainThread,
                encodeThreads: totals.threads)
        }

        // Only replace the live package once the staged one is provably complete (e.g. a PNG that
        // failed to encode must not clobber the last-known-good save). The broken stage is kept
        // in Trash for diagnosis.
        guard !tally.totals.contentWriteFailed, ProjectBackupManager.validateProject(at: stageURL) else {
            _ = ProjectBackupManager.moveToTrash(stageURL, tag: "failedsave")
            ledger.clear()
            return nil
        }

        // The live package's preview goes with the save (`ShotPreviews.handOver`): into the staged package when this
        // save writes one (it reuses what the session already cut), else deleted — the new manifest is a new token, so
        // it is stale from here on and no restore point should carry it. After the validate, which knows nothing of it.
        if destination == .liveProject { ShotPreviews.handOver(from: url, to: stageURL, carry: snapshot.previews != nil) }

        /// Stash the live package as an autosave restore point, then swap in the new one, returning
        /// where it landed. A version slot skips the stash: it is a name nothing occupies, and the
        /// live package — which is the damaged original the artist has not yet ruled on — is
        /// precisely what this write exists not to touch.
        func commitSwap(to target: URL) -> URL? {
            if destination == .liveProject {
                guard ProjectBackupManager.stashLiveProjectForSave(projectURL: url, projectID: snapshot.projectID,
                                                                  stash: stash) else {
                    try? fm.removeItem(at: stageURL)
                    return nil
                }
                // **The rename's own restore point, and it is not decoration** — TODO (57) part 2.
                // `reconciled` may aim this save at a name something already occupies — its own
                // prior landing spot, which `ProjectPackageName.isFree` allows deliberately — and
                // this line makes that occupant a restore point instead of something the `moveItem`
                // below destroys.
                if target != url, fm.fileExists(atPath: target.path) {
                    _ = ProjectBackupManager.stashLiveProjectForSave(projectURL: target,
                                                                     projectID: snapshot.projectID,
                                                                     stash: .sessionStart)
                }
                // **`origin.name` before the move**, which is `ProjectPackageLayout.tidy` step 5's
                // rule and now the save's too. The marker is `backupDirectory(forProjectAt:)`'s
                // fallback for a package whose manifest has gone unreadable — the one case where the
                // primary manifest-id lookup cannot answer — and a crash between the two lines is
                // better spent naming a package about to appear than one already gone.
                // A review reported the save's rename as leaving the marker stale until the project's
                // next save, and that is **refuted**: `refreshLatestSnapshot` rewrites it a few
                // lines below, against the URL the package landed at. MEASURED 2026-09-09 by
                // deleting each write in turn — with only this one, the suite is green; with only
                // that one, the suite is green; so **no test in this repo can catch a mutation of
                // this line**, and it stays anyway, because the end state is not what it is for. It
                // is for the kill *inside* the rename, where the two orders differ and nothing on
                // disk records which happened. The end state the pair produces is pinned by
                // `ProjectPackageRenameLogicTests`' backup-of-a-renamed-project test, driven all the
                // way through `listBackups` with an unreadable manifest rather than read off the
                // marker's own bytes.
                if target != url {
                    ProjectBackupManager.noteProjectRenamed(projectID: snapshot.projectID,
                                                            to: target.lastPathComponent)
                }
            }
            do {
                try fm.moveItem(at: stageURL, to: target)
            } catch {
                // Swap failed: put the stashed package back so the project is never missing. Nothing
                // was stashed for a version slot, and the project package was never moved out of the
                // way, so there is nothing to undo — restoring here would move a *backup* over a live
                // project that is perfectly fine.
                if destination == .liveProject {
                    // The marker first, and it is load-bearing rather than tidy: `url` no longer
                    // holds a package, so `backupDirectory(forProjectAt:)` cannot read a manifest id
                    // there and falls through to exactly this string. Pointed at a name that never
                    // appeared, the restore below would find no backup folder at all.
                    if target != url {
                        ProjectBackupManager.noteProjectRenamed(projectID: snapshot.projectID,
                                                                to: url.lastPathComponent)
                    }
                    _ = ProjectBackupManager.restoreNewestValidBackup(forProjectAt: url, trashTag: "corrupt")
                }
                try? fm.removeItem(at: stageURL)
                return nil
            }
            return target
        }

        let landed: URL?
        switch destination {
        case .liveProject:
            // **Under `PackageRenameGate`, and the reconcile is re-run here rather than reused** —
            // TODO (57) part 2. The answer computed before `writePackage` is potentially seconds old
            // by now (the encode is cel-count-scaled), and in that time another save can have taken
            // the name this one was aiming at. The gate is the part that matters: it is the shared
            // mutual-exclusion point between this rename and the launch pass's, and it is what makes
            // the registry follow the package to its new name in the same critical section as the
            // `moveItem`. See that type for the two-package fork neither check alone prevents.
            landed = PackageRenameGate.renamingOpenPackage(from: url, projectID: snapshot.projectID) {
                guard titleChanged,
                      let renamed = ProjectPackageName.reconciled(url, title: snapshot.projectName,
                                                                  projectID: snapshot.projectID) else {
                    return commitSwap(to: url)
                }
                return commitSwap(to: renamed)
            }
        case .versionSlot:
            // No gate and no rename: a version slot leaves the live package exactly where it is, so
            // there is nothing here for the launch pass to race with and nothing for the registry to
            // follow.
            landed = commitSwap(to: stagedTarget)
        }
        guard let landed else {
            ledger.clear()
            return nil
        }
        // The ledger describes `landed` from here on — recorded only now, after the rename, so an
        // entry never names a file that is not in the package at that address. A version slot
        // records nothing: the live package, which is what the next save would clone from, did
        // not change.
        if destination == .liveProject { ledger.record(ledgerEntries, landedAt: landed) }

        // Restore points: `latest` = exact copy of this save; autos rotated by count. `latest` means
        // "the last state the project file was actually in", so a version slot must not refresh it —
        // the project file did not change. **`landed`, not `url`**: after a rename the project file
        // is the one that just appeared under the new name.
        if destination == .liveProject {
            ProjectBackupManager.refreshLatestSnapshot(projectURL: landed, projectID: snapshot.projectID)
        }
        // The frames the baker held clean when the scene was frozen depict exactly the package just
        // landed: kept under its token for the next open (a version slot changes no live package).
        if destination == .liveProject, let kept = snapshot.keptBakes, let token = KeptBakes.token(ofPackageAt: landed) {
            KeptBakes.promote(kept.frames, playhead: kept.playhead,
                              root: KeptBakes.root(package: landed, renderResolution: kept.renderResolution),
                              token: token, limit: kept.limit)
        }
        // The shot's preview for the film (`ShotPreviews`): cut from the same clean frames, as R3 work after the landing.
        if destination == .liveProject, let previews = snapshot.previews, let token = KeptBakes.token(ofPackageAt: landed) {
            ShotPreviewWriter.submit(previews, package: landed, token: token, projectID: snapshot.projectID)
        }
        ProjectBackupManager.pruneBackups(forProjectID: snapshot.projectID)
        return landed
    }

    /// Writes the complete project package at `url` (used by `writeAtomically` to stage the package
    /// before the atomic swap). Runs on `saveQueue`, entirely from the snapshot — this is where the
    /// PNG and JSON encoding that used to block the main thread actually happens.
    ///
    /// Returns the wall clock of the per-cel walk alone, which is the term PERFORMANCE.md §1 claims
    /// the whole gallery wait is made of, and the ledger entries for what the walk wrote; `tally`
    /// collects what that walk spent inside itself. `reuse` is the live package the walk may clone
    /// unchanged cels out of, with the ledger that says which — see `PackageLedger`.
    private static func writePackage(_ snapshot: SaveSnapshot, to url: URL,
                                     tally: WriteTally = WriteTally(),
                                     reuse: (ledger: PackageLedger, package: URL)? = nil)
        throws -> (celWalkSeconds: Double, ledgerEntries: [UUID: PackageLedger.Entry]) {
        let fm = FileManager.default
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        // **Exactly the content directories this document needs, created once, before the fan-out** —
        // TODO (57). Before, so no worker ever races another to `createDirectory`; exactly, so a
        // pure-vector document (the owner's own) stops shipping an empty `images/` folder beside its
        // `drawings/`, which is the next question they would have asked. The conditions below mirror
        // `writeCel`'s own, one for one — a directory that is not created is a file that silently
        // does not get written.
        var roles: Set<ProjectPackageLayout.Role> = []
        for layer in snapshot.layers {
            for cel in layer.cels {
                if cel.rasterImage != nil { roles.insert(.raster) }
                if cel.bakedImage != nil { roles.insert(.baked) }
                if cel.interpolation != nil { roles.insert(.interpolation) }
                if !cel.transformTracks.isEmpty || !cel.pendingPoseBaselines.isEmpty { roles.insert(.animation) }
                if let vector = cel.vector, !vector.isEmpty {
                    roles.insert(.drawing)
                    if !vector.images.isEmpty { roles.insert(.placedImage) }
                    // A stream's last picture lands beside the placed images (STREAM.md §5.6) —
                    // only for an element that has one to write.
                    if vector.streams.contains(where: { $0.displayFrame != nil }) { roles.insert(.placedImage) }
                    if !vector.videos.isEmpty { roles.insert(.video) }
                }
            }
        }
        if !snapshot.soundFiles.isEmpty { roles.insert(.sound) }
        try ProjectPackageLayout.createDirectories(roles, in: url)
        try copySoundFiles(snapshot.soundFiles, into: url)

        var layerManifests: [LayerManifest] = []

        // **The per-cel walk, spread over cores — the save's mirror of item 9(b).** MEASURED
        // 2026-08-20 before this landed: 15.2 ms a cel at 2048x1024, of which 95.6% was `pngData()`,
        // flat from 8 cels to 32 — so the whole gallery-exit wait is one embarrassingly parallel
        // encode loop, and the file I/O it was assumed to be bounded by is 2% of it.
        //
        // **Flattened across the whole tree rather than run per layer**, for `decodeCels`' reason
        // exactly: an animator's document is a handful of layers with many cels each, and a
        // per-layer fan-out leaves most of the machine idle while the longest layer finishes.
        //
        // **Order is reconstructed from the job list, not from completion order.** `parallelMap`
        // returns results in index order and the regrouping walks that array once appending in
        // order, so each layer's cels are written to the manifest exactly as the snapshot listed
        // them — which is the order `activeCelIndex` scans on the way back in, and the one property
        // here that would be quiet if it were wrong.
        //
        // **What gets written is the same bytes to the same files whether a cel is encoded or
        // cloned** — `PackageLedger` is the memo PERFORMANCE.md §5 named as the separate risk, and
        // `writeCel` is where its fail-closed rule lives.
        let celWalkStarted = CFAbsoluteTimeGetCurrent()
        let jobs: [(layerIndex: Int, cel: SaveSnapshot.CelContent)] =
            snapshot.layers.enumerated().flatMap { layerIndex, layer in
                layer.cels.map { (layerIndex, $0) }
            }
        // Checkpoints use the same save queue as package mutation. Do this serially before any
        // worker is launched, so no worker can wait for the queue that is waiting for that worker.
        var prepared = Set<UUID>()
        var encodedSources = Set<UUID>()
        for job in jobs {
            for source in [job.cel.rasterImage, job.cel.bakedImage].compactMap({ $0 })
                + (job.cel.vector?.images.map(\.source) ?? []) {
                guard prepared.insert(source.residencyID).inserted else { continue }
                switch source.prepareForSave() {
                case .success(let checkpoint):
                    if checkpoint.encoded { encodedSources.insert(source.residencyID) }
                    tally.record(encodeSeconds: checkpoint.encodeSeconds, writeSeconds: checkpoint.writeSeconds,
                                 pngsEncoded: checkpoint.encoded ? 1 : 0, pngsReused: 0,
                                 bytesWritten: checkpoint.bytesWritten, contentWriteFailed: false)
                case .failure:
                    tally.record(encodeSeconds: 0, writeSeconds: 0, pngsEncoded: 0, pngsReused: 0,
                                 bytesWritten: 0, contentWriteFailed: true)
                }
            }
        }
        let written = PixelOps.parallelMap(jobs.count) { index in
            Result { try writeCel(jobs[index].cel, to: url, canvasSize: snapshot.canvasSize, tally: tally, reuse: reuse,
                                  encodedSources: encodedSources) }
        }
        var celManifestsByLayer = [[CelManifest]](repeating: [], count: snapshot.layers.count)
        var ledgerEntries: [UUID: PackageLedger.Entry] = [:]
        for (index, result) in written.enumerated() {
            let write = try result.get()
            celManifestsByLayer[jobs[index].layerIndex].append(write.manifest)
            ledgerEntries[write.manifest.id] = write.ledgerEntry
        }
        let celWalkSeconds = CFAbsoluteTimeGetCurrent() - celWalkStarted

        for (layerIndex, layer) in snapshot.layers.enumerated() {
            let celManifests = celManifestsByLayer[layerIndex]

            layerManifests.append(LayerManifest(
                id: layer.id,
                name: layer.name,
                hasCustomName: layer.hasCustomName,
                opacity: layer.opacity,
                isVisible: layer.isVisible,
                kind: layer.kind,
                parentFolderID: layer.parentFolderID?.uuidString,
                blendMode: layer.blendMode,
                alphaMask: layer.alphaMask,
                effect: layer.effect,
                // Empty maps to absent, which is the whole of §3.5's field-presence versioning here:
                // a document nobody has animated writes no `effectTracks` key and stays byte-for-byte
                // the manifest it was. See `LayerManifest.effectTracks`.
                effectTracks: layer.effectTracks.isEmpty ? nil : layer.effectTracks,
                // Same line for the same reason, on TODO (21)'s channel kind.
                channelTracks: layer.channelTracks.isEmpty ? nil : layer.channelTracks,
                channelBaselines: layer.channelBaselines.isEmpty ? nil : layer.channelBaselines,
                // Same line for the same reason, on §2.26's two fields.
                keyframeMarks: layer.keyframeMarks.isEmpty ? nil : layer.keyframeMarks,
                pendingBaselines: layer.pendingBaselines.isEmpty ? nil : layer.pendingBaselines,
                fill: layer.fill,
                fillReferenceOverride: layer.fillReferenceOverride,
                // §4.4's transformation layer. Optional in the model as well, so this needs no
                // empty-to-absent mapping — `effect` one field up is the same shape.
                transform: layer.transform,
                // FIGURE_3D.md §2 ruling 13: written only on a 3D layer, so every other manifest is unchanged.
                scene3D: layer.scene3D,
                // TRANSFORM_LAYER.md §5's scalar rows: zero-to-absent for the speed, for the
                // field-presence rule above; the share is optional on both sides.
                rotateSpeed: layer.rotateSpeed == 0 ? nil : layer.rotateSpeed,
                parallaxShare: layer.parallaxShare,
                shakeX: layer.shakeX == 0 ? nil : layer.shakeX,
                shakeY: layer.shakeY == 0 ? nil : layer.shakeY,
                shakeRotation: layer.shakeRotation == 0 ? nil : layer.shakeRotation,
                cels: celManifests
            ))
        }

        // **The document's brush table, and the sweep that keeps it honest** — BRUSH.md §5.4.
        //
        // Collected from this snapshot's own content, so what gets written is exactly the brushes the
        // ink references and an entry nothing references is never offered a slot. That is the whole of
        // §5.4's *"a sweep on save drops entries no stroke references"*: there is no stored numbering
        // to renumber and no second pass to half-apply, because a stroke's number is a `BrushRef` into
        // the process pool and this table is the list of the ones this document redeems.
        //
        // Both element sources are walked. A cel's display list is the obvious one; a derived cel's
        // `InterpolationRecipe` carries `LocalEdit` strokes that are reachable from nothing else, and
        // a table missing those would fail that recipe's decode on the next load.
        var collector = BrushTable.Collector()
        for layer in snapshot.layers {
            for cel in layer.cels {
                if let vector = cel.vector { collector.add(elements: vector.elements) }
                collector.add(recipe: cel.interpolation)
            }
        }
        let brushTable = collector.table
        var brushTableFileName: String?
        if !brushTable.isEmpty {
            // Beside `brushes/` in the package root rather than inside `manifest.json`: the manifest is
            // decoded in full for every gallery tile, and §2.10 makes this the least bounded thing that
            // could live there — it grows with every brush the artist edits and then draws with. The
            // same argument `CelManifest` already makes about per-cel vector data. §13's first open
            // item, settled.
            //
            // Not `try?`, for `writeCel`'s reason wearing a worse consequence: a table that failed to
            // encode and said nothing would leave `brushTableFileName` nil, the package would validate,
            // and **every stroke in the document** would fail to resolve on the next load. Nothing here
            // throws today; the point is that if something starts to, it says so.
            do {
                let name = "brushtable.json"
                try JSONEncoder().encode(brushTable).write(to: ProjectPackageLayout.resolve(name, in: url))
                brushTableFileName = name
            } catch let error as ProjectPackageLayout.AddressError {
                throw error
            } catch {
                log.error("""
                    The brush table for \(snapshot.projectName, privacy: .public) could not be written, \
                    so this package's strokes name brushes nothing can resolve: \
                    \(String(describing: error), privacy: .public)
                    """)
            }
        }

        // Persist the user's actual brush choice + imported custom brushes (Worker B's brush engine
        // owns these on CanvasManager) so they survive a save/reload, and copy the stamp textures
        // both the drawing and the palette need into the project package for self-containment.
        try copyCustomBrushTexturesIntoProject(
            importedTextureFileNames(table: brushTable,
                                     palette: snapshot.editorState.tools.profiles.presets + snapshot.customBrushes),
            projectURL: url)

        let manifest = ProjectManifest(
            id: snapshot.projectID,
            name: snapshot.projectName,
            canvasWidth: Double(snapshot.canvasSize.width),
            canvasHeight: Double(snapshot.canvasSize.height),
            canvasPadding: snapshot.canvasPadding,
            isPaddingOnTop: snapshot.isPaddingOnTop,
            fps: snapshot.fps,
            layers: layerManifests,
            modifiedAt: Date(),
            backgroundColor: snapshot.backgroundColor,
            isBackgroundVisible: snapshot.isBackgroundVisible,
            customBrushes: snapshot.customBrushes,
            folders: snapshot.folders,
            viewPresets: snapshot.viewPresets,
            animationGroups: snapshot.animationGroups,
            interpolationGuides: snapshot.interpolationGuides,
            brushTableFileName: brushTableFileName,
            soundTracks: snapshot.soundTracks,
            editorState: snapshot.editorState
        )
        // The manifest certifies a complete package. Omitting it on a failed sidecar lets the
        // existing validator reject this stage now and if its diagnostic Trash copy is restored.
        if !tally.totals.contentWriteFailed, let data = try? JSONEncoder().encode(manifest) {
            try data.write(to: ProjectPackageLayout.resolve("manifest.json", in: url))
        }

        if let thumbnailImage = snapshot.renderThumbnail(), let data = thumbnailImage.pngData() {
            try data.write(to: ProjectPackageLayout.resolve("thumbnail.png", in: url))
        }

        // **The last word on lazy directories, and the reason the role scan above is not enough** —
        // TODO (57)'s sweep. That scan reads the snapshot and says which directories the document
        // *should* fill; every one of the writes it authorises can still fail on its own. A PNG that
        // will not encode, a JSON that throws, a clip whose `assetURL` has gone — each leaves the
        // directory created and nothing in it, and the artist is then looking at an empty `videos/`
        // in a package that was saved without a word of complaint.
        //
        // Here, at the end, rather than beside each failure: the stage is a directory nothing else
        // can see (`writeAtomically` swaps it into place afterwards by rename), so this runs with no
        // reader and no other writer, which is the cheapest correctness argument available anywhere
        // on this path. `rmdir(2)` refuses a non-empty directory in the kernel, so it cannot reach a
        // file that was written.
        try ProjectPackageLayout.pruneEmptyContentDirectories(in: url)

        return (celWalkSeconds, ledgerEntries)
    }

    /// **The sound rows' files, copied whole into the staged package's `audio/`** — FILM_AND_SOUND.md §2.6,
    /// `copyAsset`'s rule and its step-order argument: a file already in the live package is copied out of
    /// it before the swap moves that package aside, and `copyItem` clones on APFS, so an unchanged recording
    /// costs no second copy. A file that cannot be copied is logged and its clip kept (a video's rule): the
    /// drawing is saved, and play says the file is missing rather than the save refusing the artist's work.
    private static func copySoundFiles(_ files: [SoundAssetID: URL], into package: URL) throws {
        let fm = FileManager.default
        for (asset, source) in files.sorted(by: { $0.key.fileName < $1.key.fileName }) {
            let destination = try ProjectPackageLayout.writeURL(named: asset.fileName, role: .sound, in: package)
            guard !fm.fileExists(atPath: destination.path) else { continue }
            do {
                try fm.copyItem(at: source, to: destination)
            } catch {
                log.error("Copying sound \(asset.fileName, privacy: .public) from \(source.path, privacy: .public) failed, so the staged package will not contain it: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// What `writeCel` produces for one cel: the manifest row, and the ledger entry that lets the
    /// next save reuse its pixel tiers.
    private struct CelWrite {
        let manifest: CelManifest
        let ledgerEntry: PackageLedger.Entry
    }

    /// The pixel tiers' file names as `writeCel` settled them — by encode or by clone — plus every
    /// package-relative path those tiers occupy. The value tiers are not here; see `CelSaveStamp`.
    private struct PixelTiers {
        var rasterFileName: String
        var rasterOmitted: Bool?
        var bakedFileName: String?
        var vectorFileName: String?
        var files: [String]
    }

    /// One cel's PNGs and JSON, written, with what each half cost recorded in `tally`.
    ///
    /// **Extracted from `writePackage`'s loop so the per-cel walk has a name and a boundary**, which
    /// is what lets `SaveProfile` say how much of a save is this and how much is everything else.
    ///
    /// It reads this cel's own snapshot content and writes only files named after this cel's id, so
    /// two cels share nothing — the same property that makes the load's `decodeCel` safe to fan out,
    /// and the reason `writePackage` runs this over cores.
    ///
    /// **The pixel tiers are cloned rather than encoded when `reuse` says the live package already
    /// holds them** — `PackageLedger`'s incremental save. The ledger's entry for this cel has to
    /// carry a stamp that `matches` the snapshot's, and every file it names has to clone; either
    /// failing sends the cel down the encode path it always took, so the worst a wrong ledger can
    /// do is cost an encode. The value tiers below are re-encoded either way.
    ///
    /// **What a wrong answer here would look like, since that is what ranks the risk.** Every path
    /// out of this function names its file after `cel.id`, which is a UUID, so two workers cannot
    /// target the same path; `UIImage` is immutable and each worker holds a different one; the
    /// `JSONEncoder` is per-call. The failure mode a fan-out could introduce is a *manifest* whose
    /// cels came back in completion order, and `writePackage` reconstructs that order from the job
    /// list rather than from completion — see its comment.
    private static func writeCel(_ cel: SaveSnapshot.CelContent, to packageURL: URL,
                                 canvasSize: CGSize, tally: WriteTally,
                                 reuse: (ledger: PackageLedger, package: URL)?, encodedSources: Set<UUID>) throws -> CelWrite {
        let cost = CelCost()
        defer {
            tally.record(encodeSeconds: cost.encodeSeconds, writeSeconds: cost.writeSeconds,
                         pngsEncoded: cost.encoded, pngsReused: cost.reused, bytesWritten: cost.bytes,
                         contentWriteFailed: cost.contentWriteFailed)
        }
        // TODO item (8): the centre of *this* canvas is what stored sample coordinates are measured
        // from, and it is the one thing the encoder needs that the payload cannot work out for
        // itself. `PackedSampleRun` writes the origin it was given into the file, so a decoder needs
        // no matching context and a forgotten origin here costs addressable range, never a wrong
        // coordinate — `SampleCodingLogicTests` pins that by saving near the edge of a canvas too
        // wide to encode about the origin.
        let sampleOrigin = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)

        var tiers: PixelTiers? = nil
        if let reuse, let entry = reuse.ledger.entry(for: cel.id), entry.stamp.matches(cel.stamp) {
            let started = CFAbsoluteTimeGetCurrent()
            if try cloneFiles(entry.files, from: reuse.package, into: packageURL) {
                let manifest = entry.manifest
                tiers = PixelTiers(rasterFileName: manifest.rasterFileName,
                                   rasterOmitted: manifest.rasterOmitted,
                                   bakedFileName: manifest.bakedImageFileName,
                                   vectorFileName: manifest.vectorFileName,
                                   files: entry.files)
                cost.reused = entry.files.filter { $0.hasSuffix(".png") || $0.hasSuffix(".jpg") }.count
            }
            cost.writeSeconds += CFAbsoluteTimeGetCurrent() - started
        }
        let pixelTiers = try tiers ?? encodePixelTiers(cel, to: packageURL, sampleOrigin: sampleOrigin, cost: cost,
                                                 encodedSources: encodedSources)

        // The interpolation recipe, when this cel is a derived one. Its own JSON file for the
        // same reason the vector payload has one: it is unbounded in size (local edits) and the
        // gallery reads every manifest in full.
        var interpolationFileName: String?
        if let recipe = cel.interpolation,
           let data = encodeJSON(recipe, cel: cel.id, sampleOrigin: sampleOrigin, cost: cost) {
            let name = ProjectPackageLayout.recordedName(for: .interpolation, cel: cel.id)
            try writeFile(data, named: name, role: .interpolation, in: packageURL, cost: cost)
            interpolationFileName = name
        }

        // The pose channels, when this cel has any — KEYFRAMES.md §3.5, and its own JSON file for
        // the two reasons above: unbounded size, and a manifest the gallery reads in full.
        // §2.27's held baseline rides in the same file, because it is the state *between* two
        // keyframes and that gap can span exactly this save.
        var animationFileName: String?
        if !cel.transformTracks.isEmpty || !cel.pendingPoseBaselines.isEmpty,
           let data = encodeJSON(CelAnimationData(tracks: cel.transformTracks,
                                                  baselines: cel.pendingPoseBaselines),
                                 cel: cel.id, sampleOrigin: sampleOrigin, cost: cost) {
            let name = ProjectPackageLayout.recordedName(for: .animation, cel: cel.id)
            try writeFile(data, named: name, role: .animation, in: packageURL, cost: cost)
            animationFileName = name
        }

        let manifest = CelManifest(id: cel.id, startFrame: cel.startFrame, frameCount: cel.frameCount,
                                   rasterFileName: pixelTiers.rasterFileName,
                                   rasterOmitted: pixelTiers.rasterOmitted,
                                   bakedImageFileName: pixelTiers.bakedFileName,
                                   vectorFileName: pixelTiers.vectorFileName,
                                   interpolationFileName: interpolationFileName,
                                   animationFileName: animationFileName)
        return CelWrite(manifest: manifest,
                        ledgerEntry: PackageLedger.Entry(stamp: cel.stamp, manifest: manifest,
                                                         files: pixelTiers.files))
    }

    /// What one `writeCel` spent — one per cel, on the worker that writes it, so no lock. Folded
    /// into `WriteTally` at the end. A class rather than `inout` counters because the helpers below
    /// and the closures inside `encodePixelTiers` all add to it, and two `inout` borrows of one
    /// local is an exclusivity violation the runtime traps on.
    private final class CelCost {
        var encodeSeconds = 0.0
        var writeSeconds = 0.0
        var encoded = 0
        var reused = 0
        var bytes = 0
        var contentWriteFailed = false
    }

    private static func encodeJSON<T: Encodable>(_ value: T, cel: UUID, sampleOrigin: CGPoint,
                                                 cost: CelCost) -> Data? {
        let started = CFAbsoluteTimeGetCurrent()
        defer { cost.encodeSeconds += CFAbsoluteTimeGetCurrent() - started }
        let encoder = JSONEncoder()
        encoder.userInfo[.sampleQuantisationOrigin] = sampleOrigin
        // Not `try?`. An encode that throws used to leave `vectorFileName` nil and save the cel
        // **empty**, which is the same silent-loss shape `VectorCanvasData`'s per-element decode
        // was built to end, arriving from the other direction. Nothing in the tree throws here
        // today; the point is that if something starts to, it says so.
        do {
            return try encoder.encode(value)
        } catch {
            // A failed archive cannot be represented by omitting the sidecar: that would
            // make the staged manifest describe an empty drawing and pass ordinary validation.
            cost.contentWriteFailed = true
            log.error("""
                Encoding \(String(describing: T.self), privacy: .public) for cel \
                \(cel.uuidString, privacy: .public) failed, so that content is not written: \
                \(String(describing: error), privacy: .public)
                """)
            return nil
        }
    }

    /// Writes one file at the address its **role** gives it — TODO (57). `name` is what the
    /// manifest records: bare for a PNG, package-relative (`drawings/…`) for the three JSON
    /// sidecars, and `ProjectPackageLayout.writePath` reads the difference off the name.
    /// Answers the path it wrote, which is what the ledger records.
    @discardableResult
    private static func writeFile(_ data: Data, named name: String, role: ProjectPackageLayout.Role,
                                  in packageURL: URL, cost: CelCost) throws -> String {
        let started = CFAbsoluteTimeGetCurrent()
        let path = try ProjectPackageLayout.writePath(named: name, role: role)
        try data.write(to: ProjectPackageLayout.resolve(path, in: packageURL))
        cost.writeSeconds += CFAbsoluteTimeGetCurrent() - started
        cost.bytes += data.count
        return path
    }

    /// The encode half of `writeCel`: the raster, fill and baked PNGs, the placed images, the stream
    /// pictures, the clips, and the display list — the body of the old per-cel loop, verbatim.
    private static func encodePixelTiers(_ cel: SaveSnapshot.CelContent, to packageURL: URL,
                                         sampleOrigin: CGPoint, cost: CelCost, encodedSources: Set<UUID>) throws -> PixelTiers {
        var files: [String] = []
        func png(_ image: UIImage) -> Data? {
            let started = CFAbsoluteTimeGetCurrent()
            let data = encodeRasterPNG(image)
            cost.encodeSeconds += CFAbsoluteTimeGetCurrent() - started
            cost.encoded += 1
            return data
        }
        /// A stream's last picture — STREAM.md §5.6's JPEG at quality 0.9, since a screen capture
        /// has no alpha to lose and a 1080p PNG per stream per save would be the larger file in a
        /// document of drawings.
        func jpeg(_ image: UIImage) -> Data? {
            let started = CFAbsoluteTimeGetCurrent()
            let data = image.jpegData(compressionQuality: Self.streamLastFrameJPEGQuality)
            cost.encodeSeconds += CFAbsoluteTimeGetCurrent() - started
            cost.encoded += 1
            return data
        }
        func write(_ data: Data, _ name: String, _ role: ProjectPackageLayout.Role) throws -> String {
            try writeFile(data, named: name, role: role, in: packageURL, cost: cost)
        }
        func json(_ payload: VectorCanvasData) -> Data? {
            encodeJSON(payload, cel: cel.id, sampleOrigin: sampleOrigin, cost: cost)
        }
        /// Copies one imported asset into the staged package — VIDEO.md §6's *"the source file is
        /// copied into the project whole"*, which is why it is a file copy rather than a re-encode:
        /// a video-only asset would discard the audio track for good.
        ///
        /// **It reads the element's `assetURL`, and that is safe only because of where this runs in
        /// `writeAtomically`'s step order.** After a load, `assetURL` names a file inside the *live*
        /// package; the save then stages a whole new package and swaps by rename, so the live one is
        /// moved aside. This copy happens during the stage, before that move — so every re-save of a
        /// video copies the live package's own asset into the new one, and the path stays valid
        /// because the swap puts the new package at the same URL. Reorder those steps and a second
        /// save writes a package with no asset in it, which the next load would report as damage.
        /// `VideoElementLogicTests.testASecondSaveKeepsTheAssetEvenWithTheImportSourceGone` is what
        /// notices.
        ///
        /// `copyItem` rather than `Data(contentsOf:)` + `write`: a clip is unbounded in size and has
        /// no business passing through memory. Its bytes are not added to `bytes`, which counts what
        /// this save *encoded*.
        func copyAsset(named name: String, from source: URL) throws {
            let fm = FileManager.default
            // `videos/` since TODO (57)'s sweep — an `.mp4` inside a folder called `images` is the
            // owner's own complaint one door over. **No migration moves an existing clip and none is
            // needed**: a clip's name lives inside the vector payload rather than the manifest, so
            // moving one would mean parsing every payload — and it does not have to, because this
            // copy reads the runtime `assetURL` the reader resolved, which already knows both
            // addresses. An old package keeps its clip in `images/` and opens forever.
            let path = try ProjectPackageLayout.writePath(named: name, role: .video)
            let destination = try ProjectPackageLayout.resolve(path, in: packageURL)
            files.append(path)
            guard !fm.fileExists(atPath: destination.path) else { return }
            let started = CFAbsoluteTimeGetCurrent()
            defer { cost.writeSeconds += CFAbsoluteTimeGetCurrent() - started }
            do {
                try fm.copyItem(at: source, to: destination)
            } catch {
                log.error("""
                    Copying asset \(name, privacy: .public) for cel \
                    \(cel.id.uuidString, privacy: .public) from \(source.path, privacy: .public) \
                    failed, so the staged package will not contain it: \
                    \(String(describing: error), privacy: .public)
                    """)
            }
        }

        // The raster tier. A cel whose texture never had a bitmap gets no PNG and says so in the
        // manifest — `fileName` is still the name the file *would* have, so the cel's identity on
        // disk does not change if it is drawn into and saved again. See `CelManifest.rasterOmitted`
        // for why the name stays non-optional, and `ProjectBackupManager.validateProject` for the
        // half of this change without which every such save would be rejected and trashed.
        // **The PNG names are untouched by (57)**, deliberately. The one family that *cannot* be
        // renamed is the placed images, whose names live inside the payload — so renaming the others
        // would buy a different inconsistency while multiplying the migration from at most three
        // renames per cel to every file in the package, and a UUID filename reads no better either
        // way.
        var tiers = PixelTiers(rasterFileName: "\(cel.id.uuidString)_raster.png", rasterOmitted: nil,
                               bakedFileName: nil, vectorFileName: nil, files: [])
        func copySource(_ source: RasterSource, named name: String, role: ProjectPackageLayout.Role) throws {
            let started = CFAbsoluteTimeGetCurrent()
            let path = try ProjectPackageLayout.writePath(named: name, role: role)
            switch source.copyPNG(to: try ProjectPackageLayout.resolve(path, in: packageURL)) {
            case .success:
                files.append(path)
                if !encodedSources.contains(source.residencyID) { cost.reused += 1 }
            case .failure: cost.contentWriteFailed = true
            }
            cost.writeSeconds += CFAbsoluteTimeGetCurrent() - started
        }
        if let rasterImage = cel.rasterImage {
            try copySource(rasterImage, named: tiers.rasterFileName, role: .raster)
        } else { tiers.rasterOmitted = true }
        if let baked = cel.bakedImage {
            let name = "\(cel.id.uuidString)_baked.png"
            try copySource(baked, named: name, role: .baked)
            tiers.bakedFileName = name
        }

        // Vector content: write the placed images' PNGs, then a JSON of the strokes + image
        // refs + overall transform (see VectorCanvasData).
        // `cel.vector` is this save's own copy (see `SaveSnapshot.CelContent`), so reading its
        // strokes/fills/images here cannot race live drawing on the original.
        if let vector = cel.vector, !vector.isEmpty {
            var imageFileNames: [UUID: String] = [:]
            for element in vector.images {
                let name = element.fileName ?? "\(cel.id.uuidString)_vec_\(element.id.uuidString).png"
                let destination = try ProjectPackageLayout.writeURL(named: name, role: .placedImage, in: packageURL)
                try element.source.copyPNG(to: destination).get()
                files.append(try ProjectPackageLayout.writePath(named: name, role: .placedImage))
                imageFileNames[element.id] = name
                if !encodedSources.contains(element.source.residencyID) { cost.reused += 1 }
            }
            // A video's bytes are copied rather than encoded — see `copyAsset`. Its name is the
            // element's own field rather than one minted here, because a video element cannot exist
            // without the file it names (`VectorVideoElement.assetFileName`).
            for element in vector.videos {
                try copyAsset(named: element.assetFileName, from: element.assetURL)
            }
            // **A stream's last picture, written by the save and by nothing else** — STREAM.md §5.6.
            // Whatever `displayFrame` holds at the snapshot: the live frame, the frozen one, or the
            // last one received before the laptop went away, which is what §2.8 asks the next open
            // to show. The name is minted per cel and per element rather than reused from the
            // element, because a split (Convert to Drawing, Split Drawing) copies an element's id into a
            // second cel, and two cels writing one name would leave whichever wrote last.
            var streamFrameFileNames: [UUID: String] = [:]
            for element in vector.streams {
                guard let frame = element.displayFrame, let data = jpeg(frame) else { continue }
                let name = "\(cel.id.uuidString)_stream_\(element.id.uuidString).jpg"
                files.append(try write(data, name, .placedImage))
                streamFrameFileNames[element.id] = name
            }
            let payload = VectorCanvasData(from: vector, imageFileNames: imageFileNames,
                                           streamFrameFileNames: streamFrameFileNames)
            if let data = json(payload) {
                // `drawings/<celID>.json` since TODO (57) — recorded in the manifest as the
                // package-relative path it is, which is the whole of the format version: a bare name
                // in this field means a package written before (57), and the reader resolves either.
                let name = ProjectPackageLayout.recordedName(for: .drawing, cel: cel.id)
                files.append(try write(data, name, .drawing))
                tiers.vectorFileName = name
            }
        }
        tiers.files = files
        return tiers
    }

    /// Clones every one of `paths` from `source` into `stage`, answering false — with the partial
    /// set removed again — if any will not clone, so the caller falls back to the encode with a
    /// clean slate. A path that already exists in the stage counts as cloned: two cels of one split
    /// clip share its file, and a worker that lost that race to its twin has what it wanted.
    ///
    /// `clonefile(2)` first, `copyItem` if the volume will not clone — the same two the backup
    /// manager's `cloneItem` reaches for, without its `removeItem` of the destination, which here
    /// would be a race between workers rather than a tidy-up.
    private static func cloneFiles(_ paths: [String], from source: URL, into stage: URL) throws -> Bool {
        // Invalid ledger addresses refuse the stage; an ordinary missing legal resource may re-encode.
        for path in paths {
            _ = try ProjectPackageLayout.resolve(path, in: source)
            _ = try ProjectPackageLayout.resolve(path, in: stage)
        }
        let fm = FileManager.default
        var cloned: [URL] = []
        for path in paths {
            let src = try ProjectPackageLayout.resolve(path, in: source)
            let dst = try ProjectPackageLayout.resolve(path, in: stage)
            if fm.fileExists(atPath: dst.path) { continue }
            if cloneRasterResource(from: src, to: dst, allowingExisting: true) {
                cloned.append(dst)
                continue
            }
            for url in cloned { try? fm.removeItem(at: url) }
            return false
        }
        return true
    }

    /// The same PNG serializer serves normal project saves and immutable source checkpoints.
    static func encodeRasterPNG(_ image: UIImage) -> Data? { image.pngData() }

    /// Resource copies stay file based on non-APFS volumes; no complete PNG passes through Data.
    private static let rasterResourceCloneLock = NSLock()

    static func cloneRasterResource(from source: URL, to destination: URL, allowingExisting: Bool = false) -> Bool {
        rasterResourceCloneLock.lock(); defer { rasterResourceCloneLock.unlock() }
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) { return allowingExisting }
        let status: Int32 = source.withUnsafeFileSystemRepresentation { sourcePath in
            destination.withUnsafeFileSystemRepresentation { destinationPath in
                guard let sourcePath, let destinationPath else { return -1 }
                return clonefile(sourcePath, destinationPath, 0)
            }
        }
        if status == 0 { return true }
        do { try fm.copyItem(at: source, to: destination); return true }
        catch { try? fm.removeItem(at: destination); return false }
    }

    // MARK: - Loading

    /// Where the load path says what it could not read.
    ///
    /// **A log line, not a banner, and that is a decision rather than an omission.** `CanvasNotice`
    /// is the app's one notice mechanism and it is a 2.6-second self-dismissing strip whose own
    /// documentation says it "does not take a tap to get rid of" — built to inform an artist about
    /// something they just tried to do and can immediately retry. A cel that loaded short is neither:
    /// it is not actionable at the moment it happens, and the artist cannot un-drop the element. The
    /// *common* case is also the benign one — an unknown `kind` is a newer file in an older build, by
    /// design — so raising a banner on it at every project open would be noise attached to a
    /// non-event.
    ///
    /// What actually protects the artwork is already here: `ProjectBackupManager` stashes the pre-save
    /// package on **every** save, so the intact original survives a load that dropped something and is
    /// restorable.
    ///
    /// **The save-semantics question this comment used to leave open has been answered.** The owner
    /// ruled on 2026-08-21: prompt once, then remember. The log lines below still say everything they
    /// said before — they are the diagnostic record, and they cover the benign unknown-`kind` case the
    /// artist is deliberately never asked about — while the *artist-facing* half now travels as
    /// `ProjectLoadDamage` to `SaveDamageGate`, which is where the "should this overwrite" decision
    /// lives. Nothing here decides anything; that was the right half of the old reasoning and it
    /// stands.
    private static let log = Logger(subsystem: "Starg.PaintSoftware", category: "ProjectLoad")

    /// Says what a per-element decode dropped, keeping the two kinds apart — an unknown discriminator
    /// is an expected version gap and logs at `notice`; a malformed known element is a defect and logs
    /// at `error`. Silent when nothing was dropped, which is every ordinary load.
    private static func report(_ decodeReport: VectorCanvasData.DecodeReport, cel: UUID, file: String) {
        guard !decodeReport.isClean else { return }
        let cel = cel.uuidString
        if !decodeReport.unknownKinds.isEmpty {
            let kinds = Set(decodeReport.unknownKinds).sorted().joined(separator: ", ")
            log.notice("""
                Vector payload \(file, privacy: .public) for cel \(cel, privacy: .public) holds \
                \(decodeReport.unknownKinds.count, privacy: .public) element(s) of unknown kind \
                [\(kinds, privacy: .public)] — written by a newer build, skipped; the rest of the cel loaded
                """)
        }
        if decodeReport.malformedCount > 0 {
            log.error("""
                Vector payload \(file, privacy: .public) for cel \(cel, privacy: .public) holds \
                \(decodeReport.malformedCount, privacy: .public) malformed element(s) of a known kind — \
                skipped; the rest of the cel loaded
                """)
        }
    }

    /// What one `load(from:)` actually spent, split into the two halves PERFORMANCE.md item 9
    /// separates: the per-cel decode fan-out, and `regenerateAllThumbnails()`.
    ///
    /// **This exists because nobody could say whether opening a project costs 200 ms or 4 s.**
    /// PERFORMANCE.md §6 calls that the largest unmeasured quantity in the app, and the spinner that
    /// shipped on 2026-08-20 changed what the wait *looks* like rather than how long it is. Two
    /// `CFAbsoluteTimeGetCurrent()` reads per project open is the whole cost of knowing.
    ///
    /// **`celCount` travels with the timings deliberately.** The decode is driven by cel count, not
    /// by canvas area — the manifest's layer/cel tree is the loop bound — so a millisecond figure
    /// without it cannot be scaled to the document the artist actually has, which is the mistake
    /// PERFORMANCE.md §1 exists to record.
    struct LoadProfile: Equatable {
        var layerCount: Int
        var celCount: Int
        /// Manifest decode, compressed-source protection and model construction, before thumbnails.
        /// This metadata/file walk does not resolve every raster/baked tier to decoded pixels.
        var decodeSeconds: Double
        /// `regenerateAllThumbnails()`. Guaranteed cache-cold: every texture the decode just built
        /// is a new object identity at version 0, so nothing memoized on cel identity can hit.
        var thumbnailSeconds: Double
        var totalSeconds: Double
        /// `CanvasManager.thumbnailRegenerationCount` at the end of the load. An integer about the
        /// calls rather than a millisecond about a machine, which is the more durable half of this
        /// instrument — see `CompositeProbe` for the same reasoning one subsystem over.
        var thumbnailRegenerations: Int
        /// Whether the per-cel decode fan-out started on the main thread. False is what
        /// `loadInBackground` is *for*, and true is what `load(from:)` promises its synchronous
        /// callers — so a test can assert the difference instead of trusting a doc comment. Item
        /// 9(b) is the kind of change that would go on passing every functional test if it silently
        /// stopped happening; this is the flag that would not.
        var decodedOnMainThread: Bool
        /// Actual owner counters after source protection, before thumbnail consumers can hydrate.
        /// The shared owner includes other open documents; an isolated owner makes a load's zero
        /// decoded-picture admission directly observable without a test-only loader path.
        var ownedRasterPicturesAfterSourceLoad = 0
        var ownedRasterBytesAfterSourceLoad = 0

        /// Milliseconds per cel — the figure that scales to a document of another size, and the one
        /// worth quoting.
        var millisecondsPerCel: Double { celCount > 0 ? totalSeconds * 1000 / Double(celCount) : 0 }

        /// The thumbnail walk's share of the whole open, 0...1.
        var thumbnailShare: Double { totalSeconds > 0 ? thumbnailSeconds / totalSeconds : 0 }
    }

    /// The profile of the most recent `load(from:)`, or nil if none has run. Read by
    /// `PerfBaselineTests`; nothing in the app reads it, and nothing branches on it.
    @MainActor private(set) static var lastLoadProfile: LoadProfile?

    /// Opens the package at `url`, blocking the caller.
    ///
    /// **The decode fan-out inside it is parallel as of item 9(b)** — see `decodeCels` — but this
    /// entry point still runs it on the calling thread, because `concurrentPerform` recruits its
    /// caller as a worker rather than releasing it. That is right for the twenty-odd tests and the
    /// one-shot paths that call this and then immediately read the result. The gallery wants
    /// `loadInBackground(from:)` instead, which is the same load with the fan-out on a queue of its
    /// own so the main thread is free to draw the spinner it was given on 2026-08-20.
    @MainActor
    static func load(from url: URL, residency: RasterResidency = .shared) -> CanvasManager? {
        let loadStarted = CFAbsoluteTimeGetCurrent()
        // TODO (57) part 2: the artist is opening this package, so the launch rename pass must
        // leave its directory name alone for the rest of this process. Registered before the
        // manifest read, which is the earliest this call knows which URL it is about to work on.
        PackageRenameGate.noteOpen(url)
        guard let manifest = loadManifest(at: url) else { return nil }
        let canvasSize = CGSize(width: manifest.canvasWidth, height: manifest.canvasHeight)
        guard let decoded = decodeCels(manifest: manifest, projectURL: url, canvasSize: canvasSize, residency: residency) else { return nil }
        return assemble(manifest: manifest, decoded: decoded, url: url, startedAt: loadStarted)
    }

    /// The same open with the per-cel decode on `loadQueue` instead of on the main thread — the
    /// gallery's path, and item 9(b).
    ///
    /// **What actually moves, and what deliberately does not.** The decode is the half that touches
    /// nothing shared: a `CelManifest` in, a `Cel` out, per cel, reading files this project owns and
    /// building objects nobody else has a reference to yet. That is now off main *and* spread over
    /// cores. Everything after it — the `CanvasManager`, its `@Published` layers, the thumbnails —
    /// stays on the main actor, because that state is what SwiftUI observes and moving it would be a
    /// change to the app's isolation model rather than to a load.
    ///
    /// **A wrong answer here is loud, which is the property that made it worth doing.** If a decode
    /// were not in fact independent, the failure is a cel with the wrong pixels or none — a blank or
    /// scrambled drawing the artist sees the instant the project opens — not a subtly slower app. The
    /// assembly order is preserved explicitly (see `decodeCels`) rather than left to completion order,
    /// so "the layers came back shuffled" is not among the ways it can go wrong.
    ///
    /// `loadManifest` stays on the calling side: it is one small JSON read, and hopping a queue for it
    /// would cost more than it saves.
    static func loadInBackground(from url: URL, residency: RasterResidency = .shared) async -> CanvasManager? {
        let loadStarted = CFAbsoluteTimeGetCurrent()
        // TODO (57) part 2: the artist is opening this package, so the launch rename pass must
        // leave its directory name alone for the rest of this process. Registered before the
        // manifest read, which is the earliest this call knows which URL it is about to work on.
        PackageRenameGate.noteOpen(url)
        guard let manifest = loadManifest(at: url) else { return nil }
        let canvasSize = CGSize(width: manifest.canvasWidth, height: manifest.canvasHeight)
        let decoded: Transfer<DecodedCels?> = await withCheckedContinuation { continuation in
            loadQueue.async {
                continuation.resume(returning: Transfer(decodeCels(manifest: manifest, projectURL: url,
                                                                   canvasSize: canvasSize, residency: residency)))
            }
        }
        guard let decoded = decoded.value else { return nil }
        return await MainActor.run {
            guard let manager = assemble(manifest: manifest, decoded: decoded, url: url,
                                         startedAt: loadStarted, generatingThumbnails: false) else { return nil }
            // Item 9(c). The thumbnails are a third of what an open used to cost (MEASURED: 96.3 ms
            // of 303.6 ms) and none of it is needed to show the artwork, so the open no longer waits
            // on it — see `CanvasManager.backfillMissingThumbnails`, which also explains why the
            // placeholder is `nil` and why a stale thumbnail is the failure this is arranged around.
            manager.startThumbnailBackfill()
            return manager
        }
    }

    /// **A package decoded for a headless render** (`HeadlessShotBake`, FILM_AND_SOUND §4.1): what
    /// `loadInBackground` decodes, made on the calling thread — an R3 job's — instead of `loadQueue`, so the
    /// scheduler sees it and parks the job around it. Handed to `assembleHeadless` on the main actor.
    struct HeadlessDecode: @unchecked Sendable {
        fileprivate let manifest: ProjectManifest
        fileprivate let decoded: DecodedCels
        let url: URL
        let started: CFAbsoluteTime

        /// Level 0's size of the canvas the package holds, in pixels.
        var canvasPixels: Int { Int(manifest.canvasWidth) * Int(manifest.canvasHeight) }
    }

    /// Reads `url`'s manifest and decodes its cels on the calling thread. Nil when either fails.
    nonisolated static func decodeHeadless(from url: URL) -> HeadlessDecode? {
        let started = CFAbsoluteTimeGetCurrent()
        guard let manifest = loadManifest(at: url) else { return nil }
        let canvasSize = CGSize(width: manifest.canvasWidth, height: manifest.canvasHeight)
        guard let decoded = decodeCels(manifest: manifest, projectURL: url, canvasSize: canvasSize,
                                       residency: .shared) else { return nil }
        return HeadlessDecode(manifest: manifest, decoded: decoded, url: url, started: started)
    }

    /// The manager for a headless render: `loadInBackground`'s assembly, with no thumbnail backfill (nothing will
    /// show it) and no rename pin (the artist has not opened it).
    @MainActor
    static func assembleHeadless(_ load: HeadlessDecode) -> CanvasManager? {
        assemble(manifest: load.manifest, decoded: load.decoded, url: load.url, startedAt: load.started,
                 generatingThumbnails: false)
    }

    /// Hands one value from the queue that made it to the actor that will own it.
    ///
    /// `Cel` holds editable texture/vector identities whose thread-safety is their owners' business.
    /// Its raster and baked pixels are immutable source handles. What the
    /// compiler cannot see is that these particular ones are *newly built and unreferenced* — the
    /// decode is the only thing that has ever touched them, it has finished, and it keeps nothing. So
    /// this is a transfer of ownership rather than sharing, which is exactly what the annotation
    /// claims and exactly as much as it claims.
    private struct Transfer<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    /// Serialises nothing and owns nothing; it exists so `loadInBackground` has a named place to run
    /// that is not the main thread and not a global queue whose QoS is somebody else's. Concurrent
    /// rather than serial because `decodeCels` fans out with `concurrentPerform` on whatever thread it
    /// lands on, and a serial queue would be a needless funnel in front of that.
    private static let loadQueue = DispatchQueue(label: "com.paintapp.ProjectStore.load",
                                                 qos: .userInitiated, attributes: .concurrent)

    /// Every cel in the document, decoded in parallel and regrouped by layer in manifest order.
    ///
    /// **Flattened across the whole tree rather than run per layer**, which is the difference between
    /// parallelising and appearing to: an animator's document is often a handful of layers with many
    /// cels each, and a per-layer fan-out over six layers leaves most of the machine idle while the
    /// longest layer finishes. Flattened, the unit of work is one cel and the tree's shape stops
    /// mattering.
    ///
    /// **Order is reconstructed from the job list, not from completion order.** `parallelMap` returns
    /// results in index order, and the regrouping walks that array once appending in order, so each
    /// layer's cels come back exactly as the manifest listed them. Cel order is not cosmetic — it is
    /// what `activeCelIndex` scans and what `addCel` maintains with an explicit sort — so this is the
    /// one property of the change that would be quiet if it were wrong, and it is therefore the one
    /// that is arranged rather than assumed.
    private static func decodeCels(manifest: ProjectManifest, projectURL: URL, canvasSize: CGSize,
                                   residency: RasterResidency) -> DecodedCels? {
        // Read before the fan-out, because `concurrentPerform` recruits its caller as one of the
        // workers: asking inside an iteration would sometimes answer for the caller's thread and
        // sometimes for a pool thread, and the question is about the caller.
        let startedOnMainThread = Thread.isMainThread
        // Read once, before the fan-out, and interned into this process's pool here rather than in
        // each worker: `BrushPool.intern` is lock-guarded, and a hundred cels racing to intern the
        // same five brushes would be a hundred acquires for one answer. What travels to the workers is
        // the finished `Remap`, which is immutable.
        let brushTable: BrushTable
        do {
            brushTable = try loadBrushTable(manifest: manifest, projectURL: projectURL)
            try ProjectRecipeMetadata.validateTextureNames(
                importedTextureFileNames(table: brushTable,
                    palette: manifest.editorState.tools.profiles.presets + manifest.customBrushes),
                in: projectURL)
        } catch { return nil }
        let brushes = brushTable.resolvingIntoPool()
        let jobs: [(layerIndex: Int, cel: CelManifest, kind: LayerKind)] =
            manifest.layers.enumerated().flatMap { layerIndex, layerManifest in
                layerManifest.cels.map { (layerIndex, $0, layerManifest.kind) }
            }
        let decoded: [DecodedCel?] = PixelOps.parallelMap(jobs.count) { index in
            do {
                return try decodeCel(jobs[index].cel, layerKind: jobs[index].kind,
                    projectURL: projectURL, canvasSize: canvasSize, brushes: brushes, residency: residency)
            } catch {
                log.error("Cannot open package resource: \(String(describing: error), privacy: .public)")
                return nil
            }
        }
        var celsByLayer = [[Cel]](repeating: [], count: manifest.layers.count)
        // **The layer's name is attached here, not in `decodeCel`.** A cel does not know which layer
        // it belongs to — that is the manifest's structure, and this is the loop that already walks
        // it. Attaching it downstream would mean either passing a name into a function that has no
        // other use for one, or asking the assembled `CanvasManager` afterwards, by which point the
        // per-cel reports have already been merged and the association is gone.
        var damageByLayer = [ProjectLoadDamage.LayerDamage](repeating: .init(), count: manifest.layers.count)
        for (index, result) in decoded.enumerated() {
            guard let result else { return nil }
            let layerIndex = jobs[index].layerIndex
            celsByLayer[layerIndex].append(result.cel)
            damageByLayer[layerIndex].merge(result.damage)
        }
        var damage = ProjectLoadDamage()
        for (layerIndex, layerManifest) in manifest.layers.enumerated() {
            var layerDamage = damageByLayer[layerIndex]
            layerDamage.layerName = layerManifest.name
            damage.add(layerDamage)
        }
        return DecodedCels(celsByLayer: celsByLayer, damage: damage,
                           startedOnMainThread: startedOnMainThread, brushTable: brushTable,
                           sourceUsage: residency.usage)
    }

    /// What `decodeCels` hands back: the cels, what the decode could not read, and which thread asked
    /// for them.
    fileprivate struct DecodedCels {
        let celsByLayer: [[Cel]]
        /// The load's own account of what it dropped, per layer. Empty on every ordinary open. This is
        /// the value that used to die in `report(_:cel:file:)` as a log line — see `ProjectLoadDamage`
        /// for why it now travels.
        let damage: ProjectLoadDamage
        let startedOnMainThread: Bool
        /// This document's brush table, carried rather than re-read: `assemble` needs it to know which
        /// imported tip files the *drawing* depends on, and reading the file twice would be two answers
        /// to one question with a window between them.
        let brushTable: BrushTable
        let sourceUsage: RasterResidency.Usage
    }

    /// One decoded cel and what decoding it cost. A pair rather than two parallel returns because the
    /// fan-out below hands back one array, and the damage has to stay beside the cel it came from long
    /// enough for `decodeCels` to know which layer that was.
    private struct DecodedCel {
        let cel: Cel
        let damage: ProjectLoadDamage.LayerDamage
    }

    /// One cel's pixels and geometry, off any particular thread.
    ///
    /// Reads files and builds objects; touches no `CanvasManager`, no `@Published` state and nothing
    /// another iteration can see. That is what makes `decodeCels` safe to fan out, and it is why this
    /// is a free function over a manifest entry rather than a method on anything.
    /// This package's brush table — BRUSH.md §5.4. Empty when the manifest names none, which is a
    /// document with no vector ink.
    ///
    /// **A named-but-unreadable table is loud and costs the ink**, deliberately. Every stroke's brush
    /// is a number redeemed against this file; with the file gone there is no honest answer, and the
    /// alternative — substituting a default brush — would put the artist's line back in a brush they
    /// never chose with nothing saying so. `validateProject` refuses such a package before a normal
    /// open reaches here; this is the path for a load that skipped it.
    private static func loadBrushTable(manifest: ProjectManifest, projectURL: URL) throws -> BrushTable {
        guard let fileName = manifest.brushTableFileName else { return BrushTable() }
        let url = try ProjectPackageLayout.resolve(fileName, in: projectURL)
        guard let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode(BrushTable.self, from: data) else {
            log.error("""
                Brush table \(fileName, privacy: .public) is missing or unreadable — every stroke in \
                this project names a brush that can no longer be resolved, and the cels load empty
                """)
            return BrushTable()
        }
        return table
    }

    private static func decodeCel(_ celManifest: CelManifest, layerKind: LayerKind,
                                  projectURL: URL, canvasSize: CGSize,
                                  brushes: BrushTable.Remap, residency: RasterResidency) throws -> DecodedCel? {
        var damage = ProjectLoadDamage.LayerDamage()
        /// Where one of this cel's files actually is — TODO (57). Every read below goes through it,
        /// **including the four whose answer never changes**: one rule, asked one way, is what stops
        /// the writer, the reader and the validator drifting apart, which is the failure this item's
        /// survey named as the one that would silently trash every save.
        func fileURL(_ name: String, _ role: ProjectPackageLayout.Role) throws -> URL {
            try ProjectPackageLayout.existingURL(named: name, role: role, cel: celManifest.id, in: projectURL)
        }
        /// Every decoder this cel uses, so none of them can be built without the brush table. The key
        /// is set even when the remap is empty, and that is the point: with it absent a stroke's stored
        /// number would be read as an address into *this process's* pool — right for an in-memory round
        /// trip and silently wrong for a file an earlier launch wrote. See `BrushPool.resolve`.
        func decoder() -> JSONDecoder {
            let decoder = JSONDecoder()
            decoder.userInfo[.brushTable] = brushes
            decoder.userInfo[ProjectPackageLayout.packageURLUserInfoKey] = projectURL
            return decoder
        }
        // Logical absence is recorded by the manifest. A named but unreadable source refuses the
        // open; it must never be converted to an empty raster because admission or file IO failed.
        // Protect compressed resources while the current package is stable, with no pixel decode.
        func protectedSource(_ url: URL) -> RasterSource? {
            switch RasterBacking.protect(url, using: residency) {
            case .success(let backing): return RasterSource.backed(by: backing, using: residency)
            case .failure:
                log.error("Required raster resource could not be protected: \(url.path, privacy: .public)")
                return nil
            }
        }
        let raster: RasterLayerTexture
        if celManifest.rasterOmitted == true {
            raster = RasterLayerTexture(size: canvasSize, residency: residency)
        } else {
            guard let source = protectedSource(try fileURL(celManifest.rasterFileName, .raster)) else { return nil }
            raster = RasterLayerTexture(size: canvasSize, source: source, strokeCount: 1)
        }
        var bakedImage: RasterSource?
        if let bakedFileName = celManifest.bakedImageFileName {
            guard let source = protectedSource(try fileURL(bakedFileName, .baked)) else { return nil }
            bakedImage = source
        }

        // Vector content: decode the JSON (the ordered display list + image refs + transform)
        // and reload each placed image's PNG. A `.vector` layer with no saved payload (never
        // drawn) still gets an empty VectorCanvas so it stays a working vector layer.
        //
        // The list is restored in its saved order, which is what preserves z-position between
        // strokes, fills, images and erase elements. A legacy payload that predates the display
        // list has no order to restore, so `VectorCanvasData.init(from:)` reconstructs the one
        // the old renderer used (fills, then images, then strokes) while decoding.
        //
        // **Three outcomes, kept apart deliberately**, because collapsing them into one `try?`
        // chain is exactly what made this a silent data-loss path. No file (nothing was saved);
        // a file that will not parse *as a payload* (unsalvageable, and loud); and a file that
        // parses with some entries unreadable — which now costs those entries alone, because
        // `VectorCanvasData` decodes element by element. An unrecognised `kind` written by a
        // newer build therefore costs one element rather than every stroke, fill and image on
        // the cel, which is the same reasoning the interpolation recipe below already applies.
        var vector: VectorCanvas?
        if let vectorFileName = celManifest.vectorFileName {
            let vectorURL = try fileURL(vectorFileName, .drawing)
            if let data = try? Data(contentsOf: vectorURL) {
                do {
                    let payload = try decoder().decode(VectorCanvasData.self, from: data)
                    // A placed image whose PNG is not in the package is dropped by
                    // `canvasSpaceElements(resolvingImages:)` and always has been. It is counted here
                    // rather than there because the resolver is the one place that knows a ref failed,
                    // and because `VectorCanvasData` is deliberately free of any notion of a project
                    // directory.
                    // Metadata preflight rejects invalid addresses. A missing legal resource keeps
                    // the existing reported-loss policy here.
                    let elements = try payload.canvasSpaceElements(resolvingImages: { ref in
                        guard case .success(let backing) = RasterBacking.protect(try fileURL(ref.fileName, .placedImage), using: .shared) else {
                            damage.images += 1
                            log.error("""
                                Placed image \(ref.fileName, privacy: .public) for cel \
                                \(celManifest.id.uuidString, privacy: .public) is missing from the package — \
                                the image is dropped and the rest of the cel loaded
                                """)
                            return nil
                        }
                        return RasterSource.backed(by: backing, using: .shared)
                    }, resolvingVideos: { ref in
                        // The placed image's story one door over: a video's payload is a file rather
                        // than a decoded picture, so what "resolves" is a path, and the existence
                        // check here is the whole of the missing-asset degradation. Existence rather
                        // than readability, deliberately — deciding a file is not a *video* needs a
                        // decoder, and VIDEO.md stage 3 owns that; a file that is present and
                        // unplayable is a stage-3 failure to report at the frame, not a stage-2
                        // reason to throw the element away at load.
                        let url = try fileURL(ref.fileName, .video)
                        guard FileManager.default.fileExists(atPath: url.path) else {
                            damage.videos += 1
                            log.error("""
                                Video asset \(ref.fileName, privacy: .public) for cel \
                                \(celManifest.id.uuidString, privacy: .public) is missing from the package — \
                                the video is dropped and the rest of the cel loaded
                                """)
                            return nil
                        }
                        return url
                    }, resolvingStreamFrames: { ref in
                        // STREAM.md §5.6: the picture the last save wrote, so the layer opens looking
                        // as it last did. Not damage when it is missing — the element is intact and
                        // the laptop will answer; the artist sees the placeholder until then.
                        guard let name = ref.lastFrameFileName else { return nil }
                        let image = UIImage(contentsOfFile: try fileURL(name, .placedImage).path)
                        if image == nil {
                            log.error("""
                                Stream picture \(name, privacy: .public) for cel \
                                \(celManifest.id.uuidString, privacy: .public) is missing from the package — \
                                the stream opens on its placeholder until the computer answers
                                """)
                        }
                        return image
                    })
                    // No `transform:`. The accessor above has already baked whatever the file carried
                    // into the geometry, so a cel loads in canvas coordinates and its own transform is
                    // identity — TODO item (12) stage 3.
                    vector = VectorCanvas(size: canvasSize, elements: elements)
                    report(payload.decodeReport, cel: celManifest.id, file: vectorFileName)
                    // Only the malformed half is damage. An unknown `kind` is a newer build's element
                    // in an older binary — see `ProjectLoadDamage` for why that is deliberately not
                    // counted, and where the thing that protects it actually lives.
                    var named = payload.decodeReport.malformedKinds.makeIterator()
                    for _ in 0..<payload.decodeReport.malformedCount {
                        damage.countMalformed(kind: named.next())
                    }
                } catch let error as ProjectPackageLayout.AddressError {
                    throw error
                } catch let error as VideoFrameMap.CodingError {
                    log.error("Cannot open video timing in cel \(celManifest.id, privacy: .public): \(String(describing: error), privacy: .public)")
                    return nil
                } catch let error as VectorGeometryCodingError {
                    log.error("Cannot open geometry in cel \(celManifest.id, privacy: .public): \(String(describing: error), privacy: .public)")
                    return nil
                } catch {
                    // The whole cel's vector content, gone: the file is present (so `validateProject`
                    // passed it) but is not a payload at all. The largest of the three losses, and the
                    // one the artist is most owed a sentence about.
                    damage.drawings += 1
                    log.error("""
                        Vector payload \(vectorFileName, privacy: .public) for cel \
                        \(celManifest.id.uuidString, privacy: .public) is not readable as a payload — \
                        the cel loads empty: \(String(describing: error), privacy: .public)
                        """)
                }
            } else {
                damage.drawings += 1
                log.error("""
                    Vector payload \(vectorFileName, privacy: .public) for cel \
                    \(celManifest.id.uuidString, privacy: .public) is missing or unreadable on disk — \
                    the cel loads empty
                    """)
            }
        }
        if vector == nil, layerKind == .vector {
            vector = .empty(size: canvasSize)
        }

        // A named recipe is part of the drawing: losing it would freeze its linked motion and
        // deformation. Propagate failure to both open paths before they can expose or save a cel.
        var interpolation: InterpolationRecipe?
        if let name = celManifest.interpolationFileName {
            do {
                interpolation = try decoder().decode(InterpolationRecipe.self,
                    from: Data(contentsOf: fileURL(name, .interpolation)))
            } catch {
                log.error("Cannot open linked cel \(celManifest.id, privacy: .public): \(String(describing: error), privacy: .public)")
                return nil
            }
        }

        // The pose channels retain their existing reported-damage policy: the motion is the
        // artist's work, and an unreported loss is one the next save makes permanent.
        var animation = CelAnimationData()
        if let animationFileName = celManifest.animationFileName {
            let animationURL = try fileURL(animationFileName, .animation)
            if let data = try? Data(contentsOf: animationURL),
               let decoded = try? decoder().decode(CelAnimationData.self, from: data) {
                animation = decoded
            } else {
                damage.animations += 1
            }
        }

        return DecodedCel(
            cel: Cel(id: celManifest.id, startFrame: celManifest.startFrame, frameCount: celManifest.frameCount,
                     raster: raster, bakedImage: bakedImage, vector: vector,
                     interpolation: interpolation,
                     transformTracks: animation.tracks,
                     pendingPoseBaselines: animation.baselines),
            damage: damage)
    }

    /// The main-actor half: everything that touches `@Published` state, given cels somebody else
    /// already decoded.
    ///
    /// **`generatingThumbnails` is the one place the two entry points genuinely differ in what they
    /// hand back, so it is a parameter rather than a hidden branch.** `load(from:)` returns a
    /// fully-formed manager because its callers read it on the next line — twenty-odd tests, and every
    /// path that reloads a package to check it. `loadInBackground` returns one whose cel thumbnails
    /// are nil and arriving, because the only caller that path has is a gallery tap, where a third of
    /// the wait is worth more than a timeline that is already populated on the first frame.
    @MainActor
    private static func assemble(manifest: ProjectManifest, decoded: DecodedCels,
                                 url: URL, startedAt loadStarted: CFAbsoluteTime,
                                 generatingThumbnails: Bool = true) -> CanvasManager? {
        let celsByLayer = decoded.celsByLayer
        // Restore this project's own custom-brush texture copies into the shared library if a
        // referenced file is missing there (project moved to another device, or the global entry
        // was deleted) — see copyCustomBrushTexturesIntoProject's doc comment for the save side.
        do {
            try restoreCustomBrushTexturesFromProject(
                importedTextureFileNames(table: decoded.brushTable,
                                         palette: manifest.editorState.tools.profiles.presets + manifest.customBrushes),
                projectURL: url)
        } catch { return nil }
        let manager = CanvasManager()
        manager.projectID = manifest.id
        manager.projectName = manifest.name
        manager.projectURL = url
        manager.packageBakeToken = KeptBakes.token(ofPackageAt: url)
        manager.canvasSize = CGSize(width: manifest.canvasWidth, height: manifest.canvasHeight)
        // No resize on load: the buffers were saved at the full padded canvasSize; padding only drives
        // the paper inset that reveals the grey margin.
        manager.canvasPadding = CGFloat(manifest.canvasPadding)
        manager.isPaddingOnTop = manifest.isPaddingOnTop
        manager.fps = manifest.fps
        manager.canvasBackgroundColor = manifest.backgroundColor.color
        manager.isCanvasBackgroundVisible = manifest.isBackgroundVisible

        manager.customBrushes = manifest.customBrushes
        // BRUSH.md §8.1: the library is app-level and the manifest's list is this *document's*.
        // A project made on another device carries brushes this library has never seen, and the two
        // lines above make them drawable; this is what makes them pickable.
        manager.adoptRestoredBrushesIntoLibrary()
        // The document-level group registry; empty for every project that never keyframed a Move.
        manager.animationGroups = manifest.animationGroups
        manager.interpolationGuides = manifest.interpolationGuides
        // Each clip's file is read from this package's `audio/` (`CanvasManager.soundFileURL`, against
        // `projectURL`, set above).
        manager.soundTracks = manifest.soundTracks

        // Restore folders.
        manager.folders = manifest.folders.map { f in
            LayerFolder(id: f.id, name: f.name, hasCustomName: f.hasCustomName,
                        isExpanded: f.isExpanded, isVisible: f.isVisible,
                        parentFolderID: f.parentFolderID, opacity: f.opacity,
                        blendMode: f.blendMode, isIsolated: f.isIsolated, alphaMask: f.alphaMask,
                        compositorRole: f.compositorRole, effect: f.effect,
                        // Absent means "nothing animated", which is what every document saved before
                        // §2.21 says and what a folder nobody has keyed says — one meaning, so the
                        // model's non-optional dictionary takes them both as empty.
                        effectTracks: f.effectTracks ?? [:],
                        // Absent means "nothing animated" here too — one meaning in both
                        // directions, so the model's non-optional dictionary takes both as empty.
                        channelTracks: f.channelTracks ?? [:],
                        channelBaselines: f.channelBaselines ?? [:],
                        // Absent means "none", one meaning in both directions — §2.26's marks and
                        // baselines follow `effectTracks`' rule exactly.
                        keyframeMarks: f.keyframeMarks ?? [],
                        pendingBaselines: f.pendingBaselines ?? [:],
                        parallaxShare: f.parallaxShare)
        }

        // Restore view presets.
        manager.viewPresets = manifest.viewPresets.map { vp in
            var vis: [UUID: Bool] = [:]
            for (key, value) in vp.layerVisibility {
                if let uuid = UUID(uuidString: key) { vis[uuid] = value }
            }
            var folderVis: [UUID: Bool] = [:]
            for (key, value) in vp.folderVisibility {
                if let uuid = UUID(uuidString: key) { folderVis[uuid] = value }
            }
            return ViewPreset(id: vp.id, name: vp.name, layerVisibility: vis, folderVisibility: folderVis)
        }

        var layers: [Layer] = []
        for (layerIndex, layerManifest) in manifest.layers.enumerated() {
            let cels = celsByLayer[layerIndex]

            let parentID = layerManifest.parentFolderID.flatMap { UUID(uuidString: $0) }
            layers.append(Layer(
                id: layerManifest.id,
                name: layerManifest.name,
                hasCustomName: layerManifest.hasCustomName,
                opacity: layerManifest.opacity,
                isVisible: layerManifest.isVisible,
                fillReferenceOverride: layerManifest.fillReferenceOverride,
                kind: layerManifest.kind,
                effect: layerManifest.effect,
                effectTracks: layerManifest.effectTracks ?? [:],
                channelTracks: layerManifest.channelTracks ?? [:],
                channelBaselines: layerManifest.channelBaselines ?? [:],
                keyframeMarks: layerManifest.keyframeMarks ?? [],
                pendingBaselines: layerManifest.pendingBaselines ?? [:],
                transform: layerManifest.transform,
                rotateSpeed: layerManifest.rotateSpeed ?? 0,
                parallaxShare: layerManifest.parallaxShare,
                shakeX: layerManifest.shakeX ?? 0,
                shakeY: layerManifest.shakeY ?? 0,
                shakeRotation: layerManifest.shakeRotation ?? 0,
                scene3D: layerManifest.scene3D,
                fill: layerManifest.fill,
                blendMode: layerManifest.blendMode,
                alphaMask: layerManifest.alphaMask,
                parentFolderID: parentID,
                cels: cels
            ))
        }

        manager.layers = layers
        migrateGroupVisibility(manager, folders: manifest.folders)
        // Last, after the layers, folders and view presets it names exist — TODO (77) — and with them
        // the tools the artist had in hand in this scene, TODO (176).
        manager.restoreEditorState(manifest.editorState)
        // What this open could not read, carried on the document rather than logged and forgotten.
        // `SaveDamageGate` is the only thing that reads it; `CanvasManager` merely holds it, which is
        // the smallest seam that gets a value produced in the vector decode to the save path.
        manager.loadDamage = decoded.damage
        let decodeFinished = CFAbsoluteTimeGetCurrent()
        if generatingThumbnails { manager.regenerateAllThumbnails() }
        let loadFinished = CFAbsoluteTimeGetCurrent()
        lastLoadProfile = LoadProfile(
            layerCount: layers.count,
            celCount: layers.reduce(0) { $0 + $1.cels.count },
            decodeSeconds: decodeFinished - loadStarted,
            thumbnailSeconds: loadFinished - decodeFinished,
            totalSeconds: loadFinished - loadStarted,
            thumbnailRegenerations: manager.thumbnailRegenerationCount,
            decodedOnMainThread: decoded.startedOnMainThread,
            ownedRasterPicturesAfterSourceLoad: decoded.sourceUsage.pixelBufferCount,
            ownedRasterBytesAfterSourceLoad: decoded.sourceUsage.pixelBytes)
        return manager
    }

    /// The one-time §4.1 / §10.3 visibility migration, run on load and only for projects that
    /// predate phase 4.
    ///
    /// Until phase 4, hiding a folder *wrote through* to every descendant, so a saved hidden group
    /// is a group whose children are each independently flagged hidden. Now the folder's own flag
    /// gates its subtree instead, and those two states are no longer the same document: the old one
    /// still renders correctly on load — everything under the group is hidden either way — but the
    /// first time the artist un-hides that group, nothing comes back, because every child is still
    /// hidden in its own right. Nothing on screen explains why.
    ///
    /// So a pre-phase-4 folder that is hidden has its descendants — layers *and* subfolders — shown.
    /// **Nothing is lost that the old behaviour had not already lost**: the write-through clobbered
    /// per-child visibility at the moment the folder was hidden, reaching subfolders as well, so
    /// "everything under a hidden group is visible" is exactly the state the old code would itself
    /// have restored on re-show. Fill reference comes back with it for free, since a layer with no
    /// explicit answer derives it from visibility (§6.6). The hidden folder itself stays hidden —
    /// that flag is the one piece of the old state that was the artist's own decision rather than a
    /// side effect.
    ///
    /// It cannot fire twice and cannot fire on anything this build wrote: the signal is the absence
    /// of `opacity` from the folder's JSON, and every save from here on writes it (see
    /// `FolderManifest.init(from:)`).
    /// Saved view presets also captured the old write-through. A preset can hide a folder the
    /// saved document shows, so repair each preset's hidden groups independently.
    @MainActor
    private static func migrateGroupVisibility(_ manager: CanvasManager, folders: [FolderManifest]) {
        guard folders.contains(where: \.wasSavedBeforeGroupProperties) else { return }

        for folder in folders {
            let hidingPresets = manager.viewPresets.indices.filter {
                manager.viewPresets[$0].folderVisibility[folder.id] == false
            }
            guard !folder.isVisible || !hidingPresets.isEmpty else { continue }

            let descendantFolders = manager.folderSubtree(folder.id).subtracting([folder.id])
            let descendantLayerIDs = Set(manager.descendantLayerIndices(ofFolder: folder.id).map { manager.layers[$0].id })

            if !folder.isVisible {
                for index in manager.layers.indices where descendantLayerIDs.contains(manager.layers[index].id) {
                    manager.layers[index].isVisible = true
                }
                for index in manager.folders.indices where descendantFolders.contains(manager.folders[index].id) {
                    manager.folders[index].isVisible = true
                }
            }

            for index in hidingPresets {
                for id in descendantLayerIDs where manager.viewPresets[index].layerVisibility[id] != nil {
                    manager.viewPresets[index].layerVisibility[id] = true
                }
                for id in descendantFolders where manager.viewPresets[index].folderVisibility[id] != nil {
                    manager.viewPresets[index].folderVisibility[id] = true
                }
            }
        }
    }
}
