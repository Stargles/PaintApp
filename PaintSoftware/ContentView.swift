import SwiftUI
import UIKit

enum AppScreen {
    case gallery
    case sizePicker
    case editor
}

struct ContentView: View {
    @State private var screen: AppScreen = .gallery
    @State private var canvasManager = CanvasManager()
    @Environment(\.scenePhase) private var scenePhase

    /// Hands the app-wide Fingers Can Paint and Render Resolution (`AppSettings`) to each document as it
    /// enters the editor, and saves every change to them as it is made.
    @State private var settingsKeeper = AppSettingsKeeper()

    /// The autosave — TODO (76). `AutosaveClock` decides *when*; this view supplies the edits, the
    /// hold and the save, because it is the one object that can see all three: the manager's edit
    /// signal, the screen, and `saveIfNeeded`. See `AutosaveDriver`.
    @StateObject private var autosave = AutosaveDriver()

    /// The save the artist started that is waiting on an answer to the damaged-save banner, or nil
    /// when nothing is being asked. See `SaveDamageGate` for the ruling this implements.
    @State private var pendingDamagedSave: PendingDamagedSave?

    /// A save held mid-flight: where it was going, and what it was going to do afterwards.
    ///
    /// The completion is the load-bearing field. `returnToGallery` passes "now show the gallery", and
    /// holding it here rather than running it is what makes the banner a question instead of a
    /// notification — the artist stays in the editor, looking at the layer the banner names, until
    /// they answer.
    private struct PendingDamagedSave: Identifiable {
        let id = UUID()
        let completion: (@MainActor () -> Void)?
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch screen {
            case .gallery:
                GalleryView(onOpenProject: openProject, onCreateNew: startNewProject,
                           initialPath: galleryReturnPath)
            case .sizePicker:
                CanvasSizePickerView(canvasManager: canvasManager,
                                     onCreated: { screen = .editor },
                                     onCancel: { screen = .gallery })
            case .editor:
                DrawingView(canvasManager: canvasManager,
                            onOpenGallery: returnToGallery,
                            damagedSave: pendingDamagedSave == nil ? nil : canvasManager.loadDamage,
                            onSaveAnyway: saveAnywayOverDamage,
                            onCancelDamagedSave: keepDamagedOriginal)
            }

            // The reopen notice after an unclean end lands on the gallery, which has no badge of its own;
            // the editor draws the same one itself (`DrawingView`).
            if screen != .editor {
                ActionRecorderIndicator()
                    .padding(.top, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        // **Nothing in the app moves for the keyboard** — the owner, 2026-10-10: *"the keyboard comes up, and
        // for some reason the entire screen gets shifted up."* One declaration at the root of every screen
        // — gallery, size picker, editor — and a field the keyboard covers is the keyboard's to cover; the
        // text tool alone pans the canvas to stay clear of it (`CanvasView.Coordinator.followTextBox`).
        .ignoringTheKeyboard()
        #if os(iOS)
        .statusBar(hidden: true)
        #endif
        // Inert unless the process was launched with `-playbackProbe`. It seeds a document, waits for
        // the bake, plays it, writes a JSON report into the container and exits — the whole of a
        // device measurement with nobody in the room. See `PlaybackProbe` for why that has to exist.
        .task {
            // Inert unless `-exportProject`. It copies a project out of the folder the artist chose
            // into this app's own container and exits, because that folder lives in Apple's File
            // Provider group and no `devicectl` domain reaches it — see `ProjectExport`. It runs
            // before the probe because it never wants a document open.
            if ProjectExport.isArmed {
                await ProjectExport.run()
                return
            }
            guard PlaybackProbe.isArmed else { return }
            // The probe's document enters the editor like any other, at the device's own Render
            // Resolution — which is what a measurement on the owner's iPad is of.
            settingsKeeper.follow(canvasManager)
            await PlaybackProbe.run(canvasManager: canvasManager) { screen = .editor }
        }
        // **The app is a dark app, and this is where it says so** (`275c5c7e`, 2026-08-30): the
        // channel-list popover rendered in system appearance, on an app that is otherwise black.
        //
        // The question was whether the answer is per surface or global, and the tree answers it. Every
        // painted surface in the editor already hard-codes its colours — `Color.black.opacity(0.82)`
        // for the layer rail, `.white` for its labels, and the timeline's chrome the same — so the
        // ones that came out wrong are exactly the ones that paint *nothing* and inherit the system's
        // appearance instead. There are about twenty of them and a per-surface fix cannot reach most:
        // a `Menu`, an `alert`, a `contextMenu` and a stock `ColorPicker` are system chrome with no
        // background to set. Two of them are not merely inconsistent but unreadable on a light-mode
        // device — `OnionSkinPanel` and `InterpolatePanel` are white text on no background at all,
        // which lands white-on-light-grey — and neither had been reported, because nobody had run the
        // app in light appearance.
        //
        // So this is one line against twenty patches, and it is the declaration `GalleryView` and both
        // `GalleryRecoveryViews` already make for themselves: the app was half-declared dark and the
        // editor was the half that was not. `GalleryView`'s own call is gone with this, being a direct
        // child of this view tree; the two recovery views keep theirs because each is the root of a
        // `.sheet`, which is its own presentation.
        //
        // It is a *preference*, not a lock on the device's setting — the artist's own light/dark
        // choice still drives every other app, and painting an artwork against a black canvas chrome
        // is what this one is for.
        .preferredColorScheme(.dark)
        // Both phases, not just the new one: `.inactive` occurs on the way out *and* on the way back,
        // so testing `newPhase` alone saved three times per app switch and stalled the return leg.
        // `ScenePhaseSaveGate` carries the reasoning and the transition matrix.
        // The autosave listens to whichever document is in the editor and stops when it leaves.
        // `isHeld` and `save` read the view's own state through the closures, which is how the
        // driver sees the screen and `saveIfNeeded` without owning either.
        .onChange(of: screen, initial: true) { _, newScreen in
            if newScreen == .editor {
                autosave.follow(canvasManager, isHeld: { autosaveIsHeld }, save: { saveIfNeeded(intent: .automatic) })
            } else {
                autosave.stop()
            }
        }
        // `initial`: the launch itself is the first time the scene is active, and no change is delivered
        // for it. See `UncleanExitWatch`.
        .onChange(of: scenePhase, initial: true) { _, newPhase in
            UncleanExitWatch.scenePhaseChanged(to: newPhase)
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            // Playback ends when the app leaves the foreground, and this is not politeness — the
            // playhead is derived from elapsed *wall* time (see `CanvasManager.play()`), so an
            // animation left playing through a two-minute phone call would come back having
            // "played" three thousand frames the artist never saw, and would pay for them on the
            // first tick after the return.
            if newPhase != .active {
                canvasManager.stopPlayback()
            }
            // The app going to the background puts a selected 3D figure down (FIGURE_3D.md §4.1).
            if newPhase == .background { canvasManager.leaveScene3D(.background) }
            if ScenePhaseSaveGate.shouldSave(from: oldPhase, to: newPhase) {
                // `.automatic`: this save must never stop to ask. There may be no screen to present
                // on and no time to present it in, and on a damaged, unanswered document it writes to
                // the project's version history instead of over the project. See `SaveDamageGate`.
                saveIfNeeded(intent: .automatic)
            }
        }
    }

    /// TODO (36): the folder the gallery was showing when "New Canvas" was tapped, so the first save
    /// lands there rather than at the top of the tree. Nil once the document has a URL of its own —
    /// `saveIfNeeded` only mints a URL on the very first save.
    @State private var newProjectFolder: URL?

    /// **TODO (87): where the gallery reopens when this document is left.** Derived from
    /// `canvasManager`'s own URL rather than tracked separately — there is then nothing to keep in
    /// sync, and `returnToGallery` always sets `screen` after its save has landed a URL, so the
    /// document just closed is still the one this reads. **A New Canvas that was cancelled has no URL
    /// and answers with the folder it was started in** (TODO (152)): the artist chose that folder by
    /// standing in it, and Cancel puts them back there. **At launch, with no document yet, it is the
    /// folder the gallery was last in** (`AppSettings.galleryFolder`, TODO (176)).
    ///
    /// `GalleryView`'s `path` is already root-first folder *names*, not URLs, precisely so a storage
    /// relocation re-roots instead of pointing at a stale absolute path — `folderComponents(of:under:)`
    /// is the existing inverse of the reduce that turns such a path back into a directory
    /// (`ProjectBackupManager.trashFolder` uses the same call for the same reason, mirroring a
    /// project's path under `Trash/`). Nil answers `[]`, the top of the tree, same as a project outside
    /// `Projects/` altogether. If the folder was since deleted or moved, `GalleryView.refresh()`'s own
    /// walk back to the nearest surviving ancestor handles it — no second mechanism needed here.
    private var galleryReturnPath: [String] {
        guard let folder = canvasManager.projectURL?.deletingLastPathComponent() ?? newProjectFolder else {
            return AppSettings.standard.galleryFolder
        }
        return ProjectBackupManager.folderComponents(of: folder, under: ProjectStore.projectsDirectory) ?? []
    }

    private func startNewProject(in folder: URL) {
        canvasManager = CanvasManager()
        handToolsToArtist()
        newProjectFolder = folder
        screen = .sizePicker
    }

    private func openProject(_ manager: CanvasManager) {
        canvasManager = manager
        handToolsToArtist()
        // The document already has a URL, so the pending folder is spent — clearing it stops a
        // later "Save As"-shaped path inheriting a folder the artist chose for something else.
        newProjectFolder = nil
        screen = .editor
    }

    /// The tools in hand as a document enters the editor. The scene's own tools came with it — a new
    /// one's at the defaults, a reopened one's from its manifest (TODO (176)) — so what is left is the
    /// app's part: each tool's preset catches up with the library (`CanvasManager.adoptLibrarySelections`,
    /// the preset the artist edited in another scene becoming the one the next stroke here uses), and
    /// the app-wide Fingers Can Paint and Render Resolution are handed over (`AppSettingsKeeper`). Here,
    /// before the editor appears, rather than in an `onAppear`, so the first stroke and the first frame
    /// both see the finished state.
    private func handToolsToArtist() {
        canvasManager.adoptLibrarySelections()
        settingsKeeper.follow(canvasManager)
    }

    // MARK: - Autosave (TODO (76))

    /// Content that is still changing outside a settled save snapshot. Both automatic saves and
    /// leaving after a background write must wait for it; playback alone does not prevent leaving.
    private var saveContentIsUnsettled: Bool {
        canvasManager.strokeIsLive || canvasManager.isUpdatingCanvas || canvasManager.hasInteractiveStatePending
    }

    /// Whether an autosave may start this instant. Every clause is a reason a snapshot taken now
    /// would either hitch something the artist is doing or capture a state they are halfway through.
    /// A save already in flight holds too: an autosave fired into one would snapshot a document whose
    /// previous snapshot has not landed — harmless to the package, and exactly the doubling the
    /// artist's own exit must not pay for.
    private var autosaveIsHeld: Bool {
        screen != .editor
            || autosave.savesInFlight > 0
            || canvasManager.isPlaying
            || saveContentIsUnsettled
    }

    /// Shows the gallery only once the save has actually landed on disk. `GalleryView` lists projects
    /// from disk in a one-shot `onAppear`, so switching screens while `ProjectStore.save`'s background
    /// write was still in flight would list the project as missing (first save) or with stale content.
    /// The wait doesn't freeze anything — the encode and write are off the main thread now, so the
    /// editor stays responsive for the moment it takes. Drawing again cancels this leave request:
    /// the newer work remains owed and the artist can tap Gallery again after it settles.
    private func returnToGallery() {
        // `.artist`: there is a person watching, waiting, who can be asked a question — the one save
        // in this app that a prompt is acceptable in front of.
        saveIfNeeded(intent: .artist) {
            // The document is leaving the screen, and `canvasManager` may go on being held a while
            // yet — see `CanvasManager.closeFrameBaker`'s own doc comment for why that means its
            // frame baker's bookkeeping and ring, not the project itself, are what get dropped here.
            canvasManager.closeFrameBaker()
            screen = .gallery
        }
    }

    private func saveIfNeeded(intent: SaveIntent, completion: (@MainActor () -> Void)? = nil) {
        let manager = canvasManager
        // A Liquify stroke holds its cel until its lift lands, a moment later, off main (LIQUIFY.md §8.2), a bent
        // raster Puppet piece goes down with a canvas-resolution picture its lane makes (PUPPET_WARP.md §3.5), and
        // Done on a live in-between's Puppet writes the lane's settled bend. The save waits for them rather than being
        // refused: this may be the app leaving the foreground, where a refused save leans on an autosave timer that
        // suspension can outrun. Which edits are held is the manager's one answer (`whenHeldEditsLand`). A background
        // task keeps the app awake meanwhile; the save's own (`ProjectStore.save`) takes over once it starts.
        if screen == .editor {
            let app = UIApplication.shared
            var task = UIBackgroundTaskIdentifier.invalid
            func release() { if task != .invalid { app.endBackgroundTask(task); task = .invalid } }
            task = app.beginBackgroundTask(withName: "save after a held edit") { release() }
            let waits = manager.whenHeldEditsLand {
                defer { release() }
                guard canvasManager === manager else { return }
                saveIfNeeded(intent: intent, completion: completion)
            }
            if waits { return }
            release()
        }
        // The third condition is CANVAS_RESIZE.md §5 rule 12: no save may *start* while a canvas
        // resize is in flight, or the package written is half old-size and half new. See
        // `ScenePhaseSaveGate.mayStartSave` for why that document opens rather than failing.
        guard ScenePhaseSaveGate.mayStartSave(screenIsEditor: screen == .editor,
                                              hasCanvas: manager.canvasSize != nil,
                                              isUpdatingCanvas: manager.isUpdatingCanvas) else {
            if screen == .editor, manager.canvasSize != nil, !autosave.clock.hasUnsavedEdits {
                autosave.saveDeferred(for: manager)
            }
            return
        }
        // An adjustable fill, an adjustable smart shape, and a mid-transform move/duplicate are all
        // UI-only state (see `CanvasManager.beginCanvasEdit`) — bake every one of them in before
        // saving, or backgrounding the app silently drops whichever was still pending. A Move box
        // between gestures holds none, and stays up (`settleInteractiveState`).
        guard manager.settleInteractiveState() else {
            manager.raise(.saveFailed)
            autosave.saveDeferred(for: manager)
            return
        }
        let url = manager.projectURL
            ?? ProjectStore.createNewProjectURL(name: manager.projectName,
                                                in: newProjectFolder ?? ProjectStore.projectsDirectory)
        manager.projectURL = url
        // This save carries every edit the autosave was waiting on, whatever started it.
        autosave.saveStarted()
        let decision = ProjectStore.save(manager, to: url, intent: intent) { landed in
            autosave.saveFinished(for: manager)
            guard canvasManager === manager, screen == .editor else { return }
            guard landed != nil else {
                manager.raise(.saveFailed)
                autosave.saveDeferred(for: manager)
                return
            }
            guard !autosave.clock.hasUnsavedEdits, !saveContentIsUnsettled else {
                if !autosave.clock.hasUnsavedEdits { autosave.saveDeferred(for: manager) }
                return
            }
            completion?()
        }
        if decision == .ask {
            autosave.saveDeferred(for: manager)
            autosave.saveFinished(for: manager)
            // Nothing was written and `completion` did not run, so the editor stays put with the
            // banner up. The two buttons below are the only ways out.
            pendingDamagedSave = PendingDamagedSave(completion: completion)
        }
    }

    /// "Save Anyway": the artist has decided the project may be rewritten without what could not be
    /// read. Answered first, so the save that follows — and every save after it for this document —
    /// takes the ordinary path.
    ///
    /// The next load of this project reports clean, because the entries it could not read are no
    /// longer in the file. That is why the answer does not need to be persisted; see
    /// `CanvasManager.damagedSaveAnswered`.
    private func saveAnywayOverDamage() {
        guard let pending = pendingDamagedSave else { return }
        pendingDamagedSave = nil
        canvasManager.damagedSaveAnswered = true
        // Back through `saveIfNeeded`, not straight to `ProjectStore.save`: the banner does not block
        // the canvas, so the artist may have started an interactive fill or shape while it was up, and
        // `settleInteractiveState` is what stops that being silently dropped.
        saveIfNeeded(intent: .artist, completion: pending.completion)
    }

    /// "Cancel": do not overwrite the original. **Not "lose what I just drew"** — the same save runs,
    /// with `.automatic`'s destination, so a complete package of the artist's work lands in the
    /// project's version history as "Unsaved changes" and the damaged project file is left exactly as
    /// it is. The banner said so before the button was pressed
    /// (`ProjectLoadDamage.consequence`).
    ///
    /// `damagedSaveAnswered` stays false on purpose: they declined to decide, so the next
    /// artist-initiated save asks again. Nothing about the file has changed, so there is nothing to
    /// stop asking about.
    private func keepDamagedOriginal() {
        guard let pending = pendingDamagedSave else { return }
        pendingDamagedSave = nil
        saveIfNeeded(intent: .automatic, completion: pending.completion)
    }
}
