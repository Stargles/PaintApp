import SwiftUI

@main
struct PaintApp: App {
    @StateObject private var startup = ProjectBackupManager.Startup()
    init() {
        // Inert unless an XCUITest passed `-uiTestAppLimitMiB` / `-uiTestBallastMiB`, simulator-only;
        // first, because the one budget is sized from the limit the first time anything reads it.
        UITestSeeds.applyDeviceLimitIfRequested()
        LargeAllocationLedger.start()
        // Scribble is refused for every text input the app ever shows, by the hook that has to be in
        // place before the first one is created. See `ScribbleRefusal`.
        ScribbleRefusal.install()
        // The keyboard's last reported frame, kept from the first launch so a menu born while it is up can place
        // itself above it (`KeyboardFrame.last`).
        KeyboardFrame.startTracking()
        // RENDER.md §2.11: **the bake is dumped between launches by default.** Synchronous and
        // before anything else, because the alternative is a race with the first document's own
        // baker — the process-lifetime bake key is built from object identities and in-memory
        // version counters (`RasterLayerTexture.version`, `VectorCanvas.version`) which restart at
        // every open, so a file left from the previous launch is a digest whose meaning is gone.
        // It is one `removeItem` on a Caches directory, not a walk.
        FrameBakeStore.purgeEverything()
        // Inert unless an XCUITest passed `-uiTestTextureBudgetBytes`, and simulator-only. First,
        // because every memo in the app reads this number and one of them is filled before the first
        // frame is drawn. See `UITestSeeds` for why a simulator cannot otherwise reproduce the
        // owner's device at all on this axis.
        UITestSeeds.applyTextureBudgetOverrideIfRequested()
        // Inert unless an XCUITest passed `-uiTestSlowBakeMillis`, and simulator-only; before the
        // first document's baker exists, which reads it at every mint.
        UITestSeeds.applyBakeDelayIfRequested()
        UITestSeeds.applyWindowDrawDelayIfRequested()
        UITestSeeds.applyFillDelayIfRequested()
        UITestSeeds.applyPuppetDelayIfRequested()
        UITestSeeds.applyStallFloorIfRequested()
        // TODO (36): resolve the artist's chosen projects folder **before** anything reads
        // `ProjectBackupManager.documentsDirectory`. Synchronous and on the main thread on purpose —
        // it is one bookmark resolve, and every line below this one asks where the library is. The
        // maintenance pass in particular would otherwise snapshot and repair inside the app
        // container while the artist's real library sat untouched in Files.
        ProjectLocation.resolveOnLaunch()
        // Inert unless an XCUITest passed one of its flags, and simulator-only; after the library is found,
        // before the upkeep and the gallery read it.
        UITestSeeds.applyProjectStatesIfRequested()
        AppSettings.standard.forgetIfRequested()
        // Kept frames (`KeptBakes`) live inside each scene's package: with the option off they are
        // stripped from every package; with it on, what no manifest asks for goes and the rest is
        // trimmed to the disk limit. Off the main thread — it walks the library.
        let keeping = AppSettings.standard.keepBakedFrames
        DispatchQueue.global(qos: .utility).async {
            let projects = ProjectBackupManager.projectsDirectory
            KeptBakes.launchPass(packages: ProjectBackupManager.allProjectPackages(), keeping: keeping,
                                 limit: BakeDiskLimit.capacity(at: projects, held: 0).map(BakeDiskLimit.bytes(capacity:)) ?? 0)
        }
        // Did the last run die in the artist's hands? Off main; a yes saves the crash report and raises
        // the fading notice. MetricKit's crash and hang diagnostics land in the same folder.
        // Liquify's GPU pipelines, compiled off main before the first touch needs them (LIQUIFY.md §8.4).
        MetalWarpEngine.warmUp()
        UncleanExitWatch.checkLaunch { _ in ActionRecorder.shared.announceCrashReport() }
        DiagnosticPayloadSink.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if startup.isReady {
                    ContentView()
                } else {
                    ProgressView("Opening gallery")
                        .accessibilityIdentifier("gallery.loading")
                }
            }
            .task { await startup.start() }
        }
    }
}
