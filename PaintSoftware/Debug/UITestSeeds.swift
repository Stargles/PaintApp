import Foundation
import CoreGraphics
import SwiftUI
import UIKit

/// **Test-only seams, each armed by its own launch argument and inert on every ordinary launch.**
/// `Services/ProjectBackupManager.swift`'s `-resetGallery` and `-simulateProjectCorruption` are the
/// existing members of this family — a recognized string in `ProcessInfo.processInfo.arguments`
/// that only an XCUITest ever passes. This is the same idea for content no test can reach any other
/// way.
enum UITestSeeds {

    /// **Makes this simulator behave like the iPad that crashes, for the one number that decides
    /// whether it does** — `-uiTestTextureBudgetBytes <n>`, armed from `PaintApp.init`.
    ///
    /// `CompositorBudget.textureBudgetBytes` is `ProcessInfo.processInfo.physicalMemory / 16`, and in
    /// a simulator that reads the **Mac's** RAM: the budget comes out at the 768 MiB cap, every memo
    /// in the app fits everything it is asked for, and the thrash the owner reported on 2026-09-08
    /// cannot be reproduced at all. That is why it shipped, and it is why a UI test asserting *"a
    /// frame flip costs no canvas-sized render"* was, without this, comparing a converged count with
    /// itself: MEASURED on 2026-09-09, deleting the fix's own refusal left every assertion in
    /// `PlaybackBakeUITests` green.
    ///
    /// **A byte count from the caller rather than a device name**, because the caller knows the
    /// canvas it is about to create and this runs before there is one. The value that reproduces an
    /// iPad 9 is `CompositorBudget.textureBytes(for: canvas) * 2` — 183.7 MB against 67.1 MB a render
    /// at 4096² is two entries, and two entries is what the test wants whatever size it draws at.
    ///
    /// Simulator-only, on `ProjectBackupManager.isSimulator`'s compile-time rule and for a milder
    /// version of its reason: this one destroys nothing, but a flag that silently made a *device*
    /// build composite under a pretend budget would be a performance report about a machine that
    /// does not exist.
    static func applyTextureBudgetOverrideIfRequested() {
        guard ProjectBackupManager.isSimulator
        else { return }
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-uiTestTextureBudgetBytes"),
              args.index(after: flag) < args.endIndex,
              let bytes = Int(args[args.index(after: flag)]), bytes > 0 else { return }
        CompositorBudget.budgetOverrideBytes = bytes
    }

    /// **Runs the simulator as an iPad with `<n>` MiB for the app, valve and all** —
    /// `-uiTestAppLimitMiB <n>`, armed first in `PaintApp.init` (before `MemoryBudget.shared` is read).
    /// The budget is sized from it as on the device, and the device valve reads it less the app's own
    /// footprint, live (`MemoryBudget.emulatedAppLimitBytes`) — on the simulator that call answers 0,
    /// so without this no test sees what a nearly full iPad does.
    ///
    /// `-uiTestBallastMiB <m>` holds `m` MiB of written memory for the app's life: what the device
    /// spends that the simulator does not count in the app (GPU textures, the screen's surfaces), so
    /// a test can put the app as near its limit as the owner's iPad is. Both simulator-only, on
    /// `applyTextureBudgetOverrideIfRequested`'s rule: a device build reads its own limit.
    static func applyDeviceLimitIfRequested() {
        guard ProjectBackupManager.isSimulator
        else { return }
        let args = ProcessInfo.processInfo.arguments
        func mib(_ flag: String) -> Int? {
            guard let index = args.firstIndex(of: flag), args.index(after: index) < args.endIndex,
                  let value = Int(args[args.index(after: index)]), value > 0 else { return nil }
            return value << 20
        }
        // Exercise a real spill and its refusal without filling the host volume.
        if args.contains("-uiTestNoSpillSpace") {
            struct FullDisk: DiskSpace { func freeBytes(at url: URL) -> Int? { 0 } }
            BakeDiskLimit.disk = FullDisk()
        }
        if let limit = mib("-uiTestAppLimitMiB") { MemoryBudget.emulatedAppLimitBytes = limit }
        if let ballast = mib("-uiTestBallastMiB"), let bytes = malloc(ballast) {
            memset(bytes, 1, ballast)
            ballastBytes = bytes
        }
    }

    /// The ballast, held for the process's life.
    nonisolated(unsafe) private static var ballastBytes: UnsafeMutableRawPointer?

    /// **Makes the pen-up render take long enough for a person to draw again inside it** —
    /// `-uiTestSlowVectorRenderMillis <n>`, read by `StrokeCanvasView.startVectorRender` and, for a
    /// layer the compositor is drawing, by the live pair's middle (`CanvasView.Coordinator
    /// .LiveActivePicture`), which is the pen-up render of a posed layer.
    ///
    /// BUGS.md's 2026-09-04 defect opens by saying it is *"confirmed by tracing every path that
    /// repaints the base, not measured"*, and the reason is timing: the window between a stroke
    /// committing and its render landing is MEASURED at **14.4 ms** on the owner's own Test1 at
    /// 4096² and **27.3 ms** at 6000² (`StrokeHandoffBench`), while one XCUITest
    /// `press(forDuration:thenDragTo:)` is most of a second. So the race is real on a pen and
    /// unreachable from a test, and no assertion in the suite could see the defect at all — which is
    /// how it survived from 2026-09-04 to 2026-09-09.
    ///
    /// This makes it reachable by slowing the *one* thing whose duration the defect is about, and
    /// nothing else: the sleep is inside the layer's R1 render job (`StrokeCanvasView.startVectorRender`), or on the
    /// sandwich's own queue for the live pair, both background workers whose job is that rasterize. The main thread
    /// is untouched, so a test that stages the race is still driving the app the artist drives.
    ///
    /// Simulator-only, on `applyTextureBudgetOverrideIfRequested`'s rule and for its reason: a flag
    /// that silently made a *device* build draw slower would be a report about a machine that does
    /// not exist.
    static let slowVectorRenderDelay: TimeInterval = {
        guard ProjectBackupManager.isSimulator
        else { return 0 }
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-uiTestSlowVectorRenderMillis"),
              args.index(after: flag) < args.endIndex,
              let millis = Int(args[args.index(after: flag)]), millis > 0 else { return 0 }
        return TimeInterval(millis) / 1000
    }()

    /// **Makes a bake take as long as it does on the owner's iPad** — `-uiTestSlowBakeMillis <n>`,
    /// armed from `PaintApp.init` into `FrameBaker.compositeDelay`.
    ///
    /// TODO (145)'s latency is the time between an edit and its bake, MEASURED at 334–365 ms of
    /// composite alone on the device and a few milliseconds here, so the picture the canvas shows
    /// inside that window — the previous bake, or the edit's live pair — is unobservable from a test
    /// without it. The sleep is on the baker's own worker queue and nowhere else, so a test that
    /// widens the window is still driving the app the artist drives.
    ///
    /// Simulator-only, on `slowVectorRenderDelay`'s rule and for its reason.
    static func applyBakeDelayIfRequested() {
        guard ProjectBackupManager.isSimulator
        else { return }
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-uiTestSlowBakeMillis"),
              args.index(after: flag) < args.endIndex,
              let millis = Int(args[args.index(after: flag)]), millis > 0 else { return }
        FrameBaker.compositeDelay = TimeInterval(millis) / 1000
    }

    /// **Makes a surface's draw take as long as it does on the owner's iPad** —
    /// `-uiTestSlowWindowDrawMillis <n>`, armed from `PaintApp.init` into `WindowSurfaceView.drawDelay`.
    ///
    /// A live element edit's window over a fill on the owner's 2668×1644 canvas takes hundreds of
    /// milliseconds to draw on the iPad 9 and a few here, so the stretch between a tick being asked
    /// for and its picture landing — the one in which the base must still be on screen, and in which
    /// the next tick waits behind it — is too short for a screenshot to be certain of reading it. The
    /// sleep is on the surface's own queue, after the clear, and nowhere else.
    ///
    /// Simulator-only, on `slowVectorRenderDelay`'s rule and for its reason.
    /// **Reports shorter main-thread stalls than the device needs reporting** —
    /// `-uiTestStallFloorMillis <n>`, armed from `PaintApp.init` into `MainThreadStallSampler`.
    ///
    /// The simulator runs this app several times faster than the owner's iPad 9, so a pass that is
    /// 150 ms there is 20 ms here and under the device floor; a test comparing what the main thread
    /// does before and after a change has to see those passes to compare them.
    ///
    /// Simulator-only, on `slowVectorRenderDelay`'s rule and for its reason.
    static func applyStallFloorIfRequested() {
        guard ProjectBackupManager.isSimulator
        else { return }
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-uiTestStallFloorMillis"),
              args.index(after: flag) < args.endIndex,
              let millis = Int(args[args.index(after: flag)]), millis > 0 else { return }
        MainThreadStallSampler.reportFloor = TimeInterval(millis) / 1000
        MainThreadStallSampler.samplingFloor = min(MainThreadStallSampler.samplingFloor,
                                                   TimeInterval(millis) / 2000)
        MainThreadStallSampler.interval = 0.002
    }

    /// **Makes a fill's render take as long as it does on a heavy scene** — `-uiTestSlowFillMillis <n>`,
    /// armed from `PaintApp.init` into `CanvasManager.fillRenderDelay`. A second tap made while the first
    /// fill is still drawing is queued (owner ruling, Nov 26); a bucket render here is a few milliseconds,
    /// under the gap XCUITest leaves between two taps, so without this no test could tap inside that
    /// window. The sleep is in the fill lane's render job and nowhere else.
    ///
    /// Simulator-only, on `slowVectorRenderDelay`'s rule and for its reason.
    static func applyFillDelayIfRequested() {
        guard ProjectBackupManager.isSimulator
        else { return }
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-uiTestSlowFillMillis"),
              args.index(after: flag) < args.endIndex,
              let millis = Int(args[args.index(after: flag)]), millis > 0 else { return }
        CanvasManager.fillRenderDelay = TimeInterval(millis) / 1000
    }

    /// **Makes a Puppet step take as long as it does on a heavy in-between** — `-uiTestSlowPuppetMillis <n>`, armed
    /// from `PaintApp.init` into `CanvasManager.puppetStepDelay`. Done waits for the lane's settled answer, which here
    /// is a few milliseconds, so no test could tap Gallery inside that wait without it. The sleep is in the lane's job
    /// and nowhere else.
    ///
    /// Simulator-only, on `slowVectorRenderDelay`'s rule and for its reason.
    static func applyPuppetDelayIfRequested() {
        guard ProjectBackupManager.isSimulator, let delay = delay(after: "-uiTestSlowPuppetMillis") else { return }
        CanvasManager.puppetStepDelay = delay
    }

    ///
    /// `-uiTestSlowStreamWindowDrawMillis <n>` slows **only a live stream's On Top windows**
    /// (`WindowSurfaceView.streamWindowDrawDelay`): since the layer and onion pictures went through window
    /// surfaces (`CanvasPictureView`, 2026-11-19) the plain seam slows the canvas's own picture too, and a
    /// test whose subject is "the canvas does not wait for the stream" needs the stream alone to be slow.
    static func applyWindowDrawDelayIfRequested() {
        guard ProjectBackupManager.isSimulator else { return }
        if let delay = delay(after: "-uiTestSlowWindowDrawMillis") { WindowSurfaceView.drawDelay = delay }
        if let delay = delay(after: "-uiTestSlowStreamWindowDrawMillis") {
            WindowSurfaceView.streamWindowDrawDelay = delay
        }
    }

    /// The positive millisecond count after `flag` in the launch arguments, in seconds.
    private static func delay(after flag: String) -> TimeInterval? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: flag), args.index(after: index) < args.endIndex,
              let millis = Int(args[args.index(after: index)]), millis > 0 else { return nil }
        return TimeInterval(millis) / 1000
    }

    /// **Puts a saved project in a state only the world outside the app makes**, armed from `PaintApp.init`
    /// before the launch upkeep reads the library; each takes the project's name at the top of the gallery.
    /// `-simulateNewerProject <name>`: as if a later version of the app had saved it.
    /// `-simulateProjectNotDownloaded <name>`: as iCloud leaves it until its files arrive, which they do
    /// when the app next goes to the background. `-simulateVideoNotDownloaded` does the same for a clip.
    /// `-simulateMissingTrashedDrawing` removes the first drawing from the test's deleted project.
    ///
    /// Simulator-only at compile time, on `-simulateProjectCorruption`'s rule: both write into a project.
    static func applyProjectStatesIfRequested() {
        guard ProjectBackupManager.isSimulator else { return }
        let args = ProcessInfo.processInfo.arguments
        func manifest(after flag: String) -> URL? {
            guard let index = args.firstIndex(of: flag), args.index(after: index) < args.endIndex else { return nil }
            return ProjectBackupManager.projectsDirectory
                .appendingPathComponent("\(args[args.index(after: index)]).\(ProjectBackupManager.projectExtension)")
                .appendingPathComponent("manifest.json")
        }
        if let url = manifest(after: "-simulateNewerProject"),
           var fields = try? ProjectRecipeMetadata.object(at: url) {
            fields["geometryVersion"] = VectorCanvasData.currentGeometryVersion + 1
            try? JSONSerialization.data(withJSONObject: fields).write(to: url, options: .atomic)
        }
        if args.contains("-simulateMissingTrashedDrawing"), let item = ProjectBackupManager.listTrash().first,
           let reader = try? ProjectRecipeMetadata.reader(in: item.url), let drawing = reader.vectorURLs.first {
            try? FileManager.default.removeItem(at: drawing)
        }
        let videos = manifest(after: "-simulateVideoNotDownloaded")?.deletingLastPathComponent().appendingPathComponent("videos")
        let clip = videos.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }.flatMap(\.first)
        if let url = manifest(after: "-simulateProjectNotDownloaded") ?? clip {
            let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
            try? FileManager.default.moveItem(at: url, to: placeholder)
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                   object: nil, queue: nil) { _ in
                try? FileManager.default.moveItem(at: placeholder, to: url)
            }
        }
    }

    /// **How long a `CanvasNotice` stays up, when a test needs to read one.**
    ///
    /// `CanvasNotice.duration` is 2.6 s, which is right for an artist and wrong for a harness: a
    /// banner that dismisses itself is gone before a loaded machine gets round to asking whether it
    /// is there, so `waitForExistence` misses it and **no timeout can fix that** — a longer wait
    /// cannot see something that has already left. MEASURED 2026-09-10:
    /// `TimingRecorderUITests.testArmingTellsTheArtistTheCanvasIsAWayToStartATake` red inside the
    /// full suite under four parallel clones and green in isolation on the same binary, which is the
    /// signature of exactly that race and not of a wrong assertion.
    ///
    /// So a test that reads a banner asks for one that waits for it. `-uiTestNoticeSeconds <n>`,
    /// read by `DrawingView`'s dismissal task. Simulator-only, on `slowVectorRenderDelay`'s rule and
    /// for its reason: a flag that silently made a *device* build hold its banners would be a report
    /// about an app nobody ships.
    static let noticeDurationOverride: TimeInterval? = {
        guard ProjectBackupManager.isSimulator
        else { return nil }
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-uiTestNoticeSeconds"),
              args.index(after: flag) < args.endIndex,
              let seconds = Double(args[args.index(after: flag)]), seconds > 0 else { return nil }
        return seconds
    }()

    /// **How long the layer rail's opacity readout stays up after the finger lifts** — TODO (59),
    /// and `noticeDurationOverride`'s problem in a second costume.
    ///
    /// The readout is on screen from touch-down to shortly after lift, which is right for an artist
    /// and unreadable to a harness: **XCUITest has no asynchronous drag**, so an accessibility read
    /// taken after `press(…thenDragTo:…)` returns is a read of the state after the lift.
    /// `GraphEditorUITests` records the attempt to get round that with an
    /// `XCTNSPredicateExpectation` built beforehand — it times out on the affirmative case and its
    /// inverted twin then passes unconditionally, which is a green test measuring nothing.
    ///
    /// So the harness asks for a readout that waits for it. `-uiTestOpacityReadoutSeconds <n>`,
    /// read by `LayerStackCell.opacityReadoutLinger`. Simulator-only, on `slowVectorRenderDelay`'s
    /// rule and for its reason.
    ///
    /// **What this does and does not buy.** With the flag the test reads a real, visible label
    /// carrying a real value, and compares it against the slider's own reported position — so the
    /// assertion is about what is drawn. What it cannot prove is the *during*: production hides the
    /// label `opacityReadoutLinger` after the lift and the flag only moves that number. The rest of
    /// the rule — that the string is the slider's percentage, resolved at the playhead — is
    /// `OpacityChannelLogicTests`' and runs in the fast tier.
    static let opacityReadoutLingerOverride: TimeInterval? = {
        guard ProjectBackupManager.isSimulator
        else { return nil }
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-uiTestOpacityReadoutSeconds"),
              args.index(after: flag) < args.endIndex,
              let seconds = Double(args[args.index(after: flag)]), seconds > 0 else { return nil }
        return seconds
    }()

    /// **VIDEO.md §8 stage 8's own gap.** Every video- or image-carrying element in this app is
    /// reached, for a real artist, through `PhotosPicker` — real system UI in a separate process
    /// that XCUITest cannot drive reliably, which is why `VideoImportLogicTests`'s own header says
    /// "the picker itself is not here" and not one XCUITest in this suite, for any feature, drives
    /// it. That leaves Convert to Drawings with nothing to test against unless something else gets a
    /// video onto a fresh document first.
    ///
    /// `-uiTestSeedVideo` answers it by calling the exact verb the picker calls,
    /// `CanvasManager.insertVideo`, on a clip this writes with the app's own encoder rather than one
    /// a person picked through the system UI. Everything from that call onward — the new vector
    /// layer, the block on the timeline, the "Convert to Drawings" row and what tapping it does — is
    /// byte-for-byte what a real import produces; only the source of the file differs.
    ///
    /// Four frames at four flat grey levels, one second at 4 fps: enough for a bake to be visibly
    /// more than one cel, and for each resulting cel's picture to be told apart from its neighbours
    /// by a single pixel probe.
    static func seedVideoIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedVideo"),
              let url = writeSeedClip() else { return }
        canvasManager.insertVideo(at: url, consumingSource: true)
    }

    /// **A sound on a fresh document, through the verb Add → Import Sound calls** — `-uiTestSeedSound`,
    /// FILM_AND_SOUND.md §6's F4a gate. The Files picker is system UI in another process, the photo picker's
    /// wall (`seedVideoIfRequested`); everything from `importSound` on — the staged copy, the measure, the
    /// track, the undo step, the transport parked and then played — is a real import's.
    ///
    /// **Ten seconds of an 8 Hz wave**, written as a plain 16-bit WAV: below anything a speaker reproduces or
    /// an ear hears, so a run on a Mac someone is using plays nothing they can hear, yet loud enough that the
    /// timeline's sound row draws a waveform (F4b) — swelling and falling each second, so it reads as sound.
    /// The device's presented samples advance exactly as they would for music. A
    /// one-frame document is stretched to two seconds so play has frames to run through; a seeded scene (the
    /// playcheck's) keeps its own length.
    static func seedSoundIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedSound"),
              canvasManager.layers.indices.contains(0), !canvasManager.layers[0].cels.isEmpty else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-seed-sound-\(UUID().uuidString).wav")
        guard (try? seedWAV(seconds: 10, sampleRate: 48_000).write(to: url)) != nil else { return }
        if canvasManager.contentEndFrame <= 1 { canvasManager.layers[0].cels[0].frameCount = 2 * canvasManager.fps }
        canvasManager.importSound(at: url) { _ in try? FileManager.default.removeItem(at: url) }
    }

    /// A mono 16-bit PCM WAV of `seconds` of the inaudible 8 Hz wave — RIFF header, `fmt ` and `data` chunks,
    /// little-endian.
    static func seedWAV(seconds: Int, sampleRate: Int) -> Data {
        let dataBytes = seconds * sampleRate * 2
        var data = Data()
        func le<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + dataBytes)); data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); le(UInt32(16)); le(UInt16(1)); le(UInt16(1))
        le(UInt32(sampleRate)); le(UInt32(sampleRate * 2)); le(UInt16(2)); le(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); le(UInt32(dataBytes))
        for i in 0..<(seconds * sampleRate) {
            let t = Double(i) / Double(sampleRate)
            let swell = 0.25 + 0.5 * abs(sin(Double.pi * t))
            le(Int16(swell * sin(2 * Double.pi * 8 * t) * Double(Int16.max)))
        }
        return data
    }

    /// The clip `-uiTestSeedVideo` and `-uiTestPrimeVideo` both start from: four frames at four flat
    /// grey levels, square, one second at 4 fps. Nil when the write fails — nothing a seed can do
    /// about that, and the test that armed it finds no video and fails loudly there, which is the
    /// honest outcome rather than a silently-empty seed pretending to have worked.
    private static func writeSeedClip() -> URL? {
        let levels: [UInt8] = [40, 110, 180, 250]
        let side = 64
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("uitest-seed-video-\(UUID().uuidString).mp4")
        do {
            let writer = AppleMovieWriter()
            try writer.begin(writingTo: url, format: MovieFormat(width: side, height: side, frameRate: 4, sound: nil))
            for (index, level) in levels.enumerated() {
                try writer.appendFrame(Self.flatFrame(level, side: side), at: index)
            }
            try writer.finish()
        } catch {
            return nil
        }
        return url
    }

    /// **A full Recent strip** — `-uiTestSeedColorHistory`, for TODO's colour-panel fit.
    ///
    /// The strip is "the last colours actually used to paint" in this scene (`ColorPanelState`), so the
    /// only way to a full one is `recentCapacity` strokes in as many colours — a few minutes of hex-field
    /// typing to assert one layout fact. This records twenty distinct colours through `recordPainted`,
    /// the verb a stroke's end calls, oldest first so the strip reads newest-first as it does for an
    /// artist.
    static func seedColorHistoryIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedColorHistory") else { return }
        for step in 0..<ColorPanelState.recentCapacity {
            let hue = Double(step) / Double(ColorPanelState.recentCapacity)
            canvasManager.colorPanel.recordPainted(Color(hue: hue, saturation: 0.8, brightness: 0.9))
        }
    }

    /// **A transformation layer above the drawing layer that carries it a fifth of the canvas to the
    /// right** — `-uiTestSeedMovedTransformLayer`, for the media a picker or a pasteboard hands the app
    /// and that therefore have to land *after* the pose exists: `-uiTestPrimeImage`, `-uiTestPrimeVideo`
    /// and `-uiTestSeedImage` (TODO (149)'s follow-up). Authoring it by hand — `+` → Transform Layer, its
    /// Move row, a drag of the box, Done — leaves the primed object nothing to be primed by, because the
    /// picture is primed at document creation and the pen would place it on the first touch of that
    /// drag. The values are the ones `transformMoveRow` ends at, as `seedKeyframedMoveIfRequested`'s are.
    /// The drawing layer stays active, so everything placed lands under the pose.
    static func seedMovedTransformLayerIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedMovedTransformLayer"),
              let size = canvasManager.canvasSize else { return }
        canvasManager.addTransformLayer()
        canvasManager.layers[canvasManager.layers.count - 1].transform = LayerPose(
            pose: PoseQuad(box: CGRect(origin: .zero, size: size),
                           mappedBy: CGAffineTransform(translationX: size.width * 0.2, y: 0)),
            mode: .move)
        canvasManager.currentLayerIndex = 0
    }

    /// **A picture on a fresh document, the way an import leaves it — held in the Move box** —
    /// `-uiTestSeedImage`, for TODO (120).
    ///
    /// The photo picker is `seedVideoIfRequested`'s wall: system UI in another process, driven by no
    /// XCUITest in this suite. This calls the verb Actions → Paste calls, `insertImage`, on a picture
    /// the app draws itself, so everything from there — the placement, the fit, the lift into the Move
    /// box — is a real paste's. (Add → Insert Photo primes the pen instead: `-uiTestPrimeImage`.)
    ///
    /// **Four times wider than tall and black**, for what a test has to tell apart: the Move box of a
    /// wide picture is a wide rectangle, where a box that circumscribed it would be a square, and a
    /// black rectangle on the white paper is what `inkProbe` reads as ink.
    static func seedImageIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedImage") else { return }
        let size = CGSize(width: 240, height: 60)
        let picture = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        canvasManager.insertImage(picture)
    }

    /// Playcheck's short version of LayerOrderUITests. A lower blue band and an upper red
    /// Multiply post cross in black. The actual panel tap belongs to the test.
    static func seedRasterCrossIfRequested(into manager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedRasterCross"),
              let size = manager.canvasSize else { return }
        func band(_ color: UIColor, _ rect: CGRect) {
            let image = UIGraphicsImageRenderer(size: rect.size, format: PixelOps.transparentFormat()).image { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: rect.size))
            }
            guard manager.addLayer(),
                  case .success = manager.layers[manager.currentLayerIndex].cels[0].raster.restore(patch: image, at: rect.origin)
            else { preconditionFailure("Cannot prepare raster crossing") }
            manager.layers[manager.currentLayerIndex].cels[0].raster.setStrokeCount(1)
        }
        let w = size.width, h = size.height
        band(.blue, CGRect(x: w / 4, y: h * 3 / 8, width: w / 2, height: h / 16))
        band(.red, CGRect(x: w * 7 / 16, y: h / 4, width: w / 16, height: h / 2))
    }

    /// **A picture primed for the pen, the way Add → Insert Photo leaves it** — `-uiTestPrimeImage`, for
    /// TODO (149)'s cold-start test. The picker is the wall `seedImageIfRequested` describes; this calls
    /// the verb the picker's caller calls, `primeImage`, on a black picture four times wider than tall, so
    /// a test can tell the picture's own shape from a square: the drag keeps the aspect.
    static func primeImageIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestPrimeImage") else { return }
        let size = CGSize(width: 240, height: 60)
        let picture = UIGraphicsImageRenderer(size: size, format: PixelOps.transparentFormat()).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        canvasManager.primeImage(picture)
    }

    /// **A clip primed for the pen** — `-uiTestPrimeVideo`, the video twin of `primeImageIfRequested`:
    /// the same clip `-uiTestSeedVideo` writes, handed to the verb Add → Insert Video's caller calls,
    /// `primeVideo`, which owns the file from there.
    static func primeVideoIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestPrimeVideo"),
              let url = writeSeedClip() else { return }
        if !canvasManager.primeVideo(at: url) { try? FileManager.default.removeItem(at: url) }
    }

    /// **TODO (53)'s document, which is the owner's own `AnimationTest`**: ink on a vector layer that
    /// holds for the whole scene, and a transformation layer above it carrying two pose keys, so
    /// every frame of playback is a different picture of the same strokes.
    ///
    /// **Seeded rather than authored, for `seedVideoIfRequested`'s reason applied to gestures rather
    /// than to a system picker.** Reaching this state by hand is a dozen taps across the layer panel,
    /// its options menu and the graph editor's keyframe marks, and a UI test that spent them would be
    /// testing those three surfaces rather than the one thing it is for — whether the canvas serves a
    /// keyframed move off the bake instead of rasterizing it per tick. Every field below is the value
    /// the real writers store: `addTransformLayer` then `Layer.transform`, which is what
    /// `transformMoveRow` and `setContainerPoseKey` end at.
    ///
    /// The ink is one horizontal stroke, thick enough that a single pixel probe finds it, and the move
    /// is a translation large enough that the probe point which is ink at frame 0 is paper at the last
    /// frame. That is what lets a test tell "the pose is on screen" from "the pose is anywhere".
    static func seedKeyframedMoveIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedKeyframedMove"),
              let size = canvasManager.canvasSize else { return }
        guard let celIndex = canvasManager.activeCelIndex(inLayer: canvasManager.layers.count - 1,
                                                          atFrame: 0),
              let vector = canvasManager.layers[canvasManager.layers.count - 1].cels[celIndex].vector
        else { return }
        var brush = canvasManager.toolProfiles.brush.preset
        brush.size = size.height / 8
        vector.addStroke(VectorStroke(
            id: UUID(), brush: brush,
            color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
            size: brush.size, opacity: 1,
            samples: StrokeSamples([VectorSample(x: size.width * 0.2, y: size.height * 0.5, pressure: 1),
                                    VectorSample(x: size.width * 0.5, y: size.height * 0.5, pressure: 1)],
                                   channels: .pressureOnly)))

        canvasManager.addTransformLayer()
        let box = CGRect(origin: .zero, size: size)
        let mover = canvasManager.layers.count - 1
        canvasManager.layers[mover].transform = LayerPose(
            pose: PoseQuad(restingIn: box),
            track: TransformTrack(box: box, curves: [.x: AnimationCurve(keys: [
                .init(frame: 0, value: Double(box.midX)),
                .init(frame: 11, value: Double(box.midX + size.width * 0.4))])]))
        canvasManager.currentLayerIndex = 0
    }

    /// **TODO (54)'s document: one scene that is half a move and half a hold**, so the control and
    /// the case under test are the same twelve frames of the same file.
    ///
    /// The owner, 2026-09-07: *"Lets say a frame in the animation is held for a couple cels where
    /// nothing changes. The bake and cache seems to re-render each frame even though they are the
    /// same."*
    ///
    /// Same construction as `seedKeyframedMoveIfRequested` — ink on a vector layer that holds the
    /// whole scene, a transformation layer above it — with **the last pose key at frame 4 instead of
    /// at the end**. `AnimationCurve` clamps past its last key, so frames 5–11 all resolve to the
    /// frame-4 pose: seven frames whose every render input is byte-identical, sitting immediately
    /// after five that all differ.
    ///
    /// **Both halves in one document is the whole point of the fixture.** An assertion that a count
    /// does not move across a hold measures nothing on its own — a counter that is broken, unpublished
    /// or never reached passes it. Walking 0→4 first, in the same launch and against the same
    /// instrument, is what makes the number that does not move afterwards mean something. It is also
    /// why the move is first: a fixture that held first would leave "the count was already stuck"
    /// available as an explanation.
    static func seedHoldAfterMoveIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedHoldAfterMove"),
              let size = canvasManager.canvasSize else { return }
        guard let celIndex = canvasManager.activeCelIndex(inLayer: canvasManager.layers.count - 1,
                                                          atFrame: 0),
              let vector = canvasManager.layers[canvasManager.layers.count - 1].cels[celIndex].vector
        else { return }
        var brush = canvasManager.toolProfiles.brush.preset
        brush.size = size.height / 8
        vector.addStroke(VectorStroke(
            id: UUID(), brush: brush,
            color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
            size: brush.size, opacity: 1,
            samples: StrokeSamples([VectorSample(x: size.width * 0.2, y: size.height * 0.5, pressure: 1),
                                    VectorSample(x: size.width * 0.5, y: size.height * 0.5, pressure: 1)],
                                   channels: .pressureOnly)))

        canvasManager.addTransformLayer()
        let box = CGRect(origin: .zero, size: size)
        let mover = canvasManager.layers.count - 1
        canvasManager.layers[mover].transform = LayerPose(
            pose: PoseQuad(restingIn: box),
            track: TransformTrack(box: box, curves: [.x: AnimationCurve(keys: [
                .init(frame: 0, value: Double(box.midX)),
                .init(frame: 4, value: Double(box.midX + size.width * 0.4))])]))
        canvasManager.currentLayerIndex = 0
    }

    /// **The owner's `Test1`, which is the document with nothing special about it at all**: three
    /// ordinary vector layers, two frames, a separate cel per layer per frame, Normal mode
    /// throughout — no folder, no mask, no blend mode, no effect, no pose.
    ///
    /// That last sentence is the whole fixture. Every other seed here builds something Core
    /// Animation's flat row of hosts cannot draw, and so engages the compositor by the containment
    /// `needsCompositorOnCanvas` has always applied. This one deliberately does not, because the
    /// defect it exists to catch is that **a document Core Animation draws perfectly well at rest
    /// cannot afford to be drawn that way while the frames are flipping** — one canvas-sized vector
    /// render per layer per flip, against a memo that on the owner's iPad 9 holds two of them.
    ///
    /// Two frames rather than twelve because that is what they reported and it is the harder case:
    /// a two-frame loop revisits the same six cels twice a second, so a memo that held even one lap
    /// would hide the defect entirely.
    ///
    /// One distinct stroke per cel, at a distinct height, so that no two cels render to the same
    /// picture and nothing can dedupe them by accident.
    ///
    /// `-uiTestSeedAnimationShape <layers>x<frames>` changes the shape — the owner's November 18 Test1
    /// is five layers, and a loop long enough that every flip is a different picture.
    static func seedPlainAnimationIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedPlainAnimation"),
              let size = canvasManager.canvasSize else { return }
        let shape = (UserDefaults.standard.string(forKey: "uiTestSeedAnimationShape") ?? "3x2")
            .split(separator: "x").compactMap { Int($0) }
        let layerCount = shape.count == 2 ? max(1, shape[0]) : 3
        let frameCount = shape.count == 2 ? max(1, shape[1]) : 2
        // A tenth of the canvas between strokes, closer when there are more than six to fit in.
        let step = min(0.1, 0.6 / CGFloat(max(1, layerCount * frameCount - 1)))
        var brush = canvasManager.toolProfiles.brush.preset
        brush.size = size.height * min(1 / 24, step / 2)
        // `createCanvas` has already added the first one.
        for _ in 1..<layerCount { canvasManager.addVectorLayer() }
        for layerIndex in 0..<layerCount {
            canvasManager.layers[layerIndex].cels = (0..<frameCount).map { frame in
                let cel = Cel(id: UUID(), startFrame: frame, frameCount: 1,
                              raster: .empty(size: size), vector: .empty(size: size))
                let y = size.height * (0.2 + step * CGFloat(layerIndex * frameCount + frame))
                cel.vector?.addStroke(VectorStroke(
                    id: UUID(), brush: brush,
                    color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1),
                    size: brush.size, opacity: 1,
                    samples: StrokeSamples([VectorSample(x: size.width * 0.15, y: y, pressure: 1),
                                            VectorSample(x: size.width * 0.85, y: y, pressure: 1)],
                                           channels: .pressureOnly)))
                return cel
            }
        }
        canvasManager.currentLayerIndex = 0
        canvasManager.currentFrame = 0
    }

    /// `seedHideSceneIfRequested`'s layout. **Mirrored in `HideSceneUITests.Scene`**, which reads it: the
    /// UI-test target does not compile this file.
    enum HideScene {
        static let frames = 3
        static let activeLayer = 0
        static let gradedLayer = 1
        /// The owner's Vector 3 and Layer 6 together: 2,913 + 3,987.
        static let upperStrokes = 6_900
        static let bandY: CGFloat = 0.5
        static let bandWidth: CGFloat = 0.06
        static let postX: CGFloat = 0.38
        /// The lower heavy layer's green mark across the band — what shows that layer is drawn.
        static let markX: CGFloat = 0.5
    }

    /// **TODO 190's scene: the owner's Test1 as his Dec 5 recording holds it** — `-uiTestSeedHideScene`.
    ///
    /// One isolated Normal folder holding, bottom to top: the **active** layer, a wide red band across
    /// the middle of the paper; a **graded** vector layer (HSV Shift, the hue turned half way round)
    /// whose one wide stroke masks the band's left end; and two **heavy** layers of grey scribbles,
    /// `HideScene.upperStrokes` between them, in the paper's top and bottom thirds — the owner's Vector 3
    /// and Layer 6. The top one also draws a blue post across the band left of its middle, clear of the layer rail. Three frames, each
    /// with a cel of its own on every layer, so a toggle dirties three bakes.
    ///
    /// What it shows: the band under the post is blue when the stack is in order and red when the
    /// active layer is drawn over the layers above it (TODO 20); the band under the grade is red once
    /// the graded layer is hidden, its hue turned when it is shown; the band under the lower heavy
    /// layer's green mark is green while that layer is drawn.
    static func seedHideSceneIfRequested(into canvasManager: CanvasManager) {
        let liveZoom = ProcessInfo.processInfo.arguments.contains("-uiTestSeedLiveZoom")
        guard liveZoom || ProcessInfo.processInfo.arguments.contains("-uiTestSeedHideScene"),
              let size = canvasManager.canvasSize else { return }
        var brush = canvasManager.toolProfiles.brush.preset
        brush.size = size.height / 400
        func line(_ points: [CGPoint], _ colour: CodableColor, width: CGFloat) -> VectorStroke {
            VectorStroke(id: UUID(), brush: brush, color: colour, size: width, opacity: 1,
                         samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                                channels: .pressureOnly))
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: size.width * x, y: size.height * y) }
        // A fixed generator: every run draws the same scribbles, so a timing compares across builds.
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
        }
        let grey = CodableColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1)
        func scribbles(_ count: Int) -> [VectorStroke] {
            (0..<count).map { _ in
                let top = random() < 0.5
                var point = at(0.05 + random() * 0.9, top ? 0.04 + random() * 0.30 : 0.66 + random() * 0.30)
                let points = (0..<12).map { _ -> CGPoint in
                    point.x += (random() - 0.5) * size.width * 0.02
                    point.y += (random() - 0.5) * size.height * 0.02
                    return point
                }
                return line(points, grey, width: brush.size)
            }
        }
        // Dec 25 Test1, isolated to the single visible cel. The blue line reaches from
        // outside the close-up into it. Four real strokes will land just below its right end.
        if liveZoom {
            let cel = Cel(id: UUID(), startFrame: 0, frameCount: 1,
                          raster: .empty(size: size), vector: .empty(size: size))
            if !ProcessInfo.processInfo.arguments.contains("-uiTestLiveZoomLineOnly") {
                for stroke in scribbles(3_767) { cel.vector?.addStroke(stroke) }
            }
            cel.vector?.addStroke(line([at(0.2, 0.46), at(0.7, 0.46)],
                                       CodableColor(red: 0, green: 0, blue: 1, alpha: 1),
                                       width: size.width / 50))
            canvasManager.layers[0].cels = [cel]
            canvasManager.isOnionSkinEnabled = false
            canvasManager.pencilOnlyDrawing = false
            canvasManager.toolProfiles.brush.size = size.width / 80
            canvasManager.brushColor = .red
            return
        }
        guard let folder = canvasManager.addFolder(name: "Folder") else { return }
        for _ in 1..<4 { canvasManager.addVectorLayer() }
        let band = size.height * HideScene.bandWidth
        for layerIndex in 0..<4 {
            canvasManager.layers[layerIndex].parentFolderID = folder
            canvasManager.layers[layerIndex].cels = (0..<HideScene.frames).map { frame in
                let cel = Cel(id: UUID(), startFrame: frame, frameCount: 1,
                              raster: .empty(size: size), vector: .empty(size: size))
                var strokes: [VectorStroke]
                switch layerIndex {
                case HideScene.activeLayer:
                    strokes = [line([at(0.1, HideScene.bandY), at(0.9, HideScene.bandY)],
                                    CodableColor(red: 0.9, green: 0, blue: 0, alpha: 1), width: band)]
                case HideScene.gradedLayer:
                    strokes = [line([at(0.12, HideScene.bandY), at(0.26, HideScene.bandY)], grey, width: band * 2)]
                case HideScene.gradedLayer + 1:
                    strokes = scribbles(HideScene.upperStrokes * 2 / 5)
                    strokes.append(line([at(HideScene.markX, HideScene.bandY - 0.1), at(HideScene.markX, HideScene.bandY + 0.1)],
                                        CodableColor(red: 0, green: 0.8, blue: 0, alpha: 1), width: band / 2))
                default:
                    strokes = scribbles(HideScene.upperStrokes * 3 / 5)
                    strokes.append(line([at(HideScene.postX, HideScene.bandY - 0.1), at(HideScene.postX, HideScene.bandY + 0.1)],
                                        CodableColor(red: 0, green: 0, blue: 0.9, alpha: 1), width: band / 2))
                }
                // The frame's own mark, so no two frames bake to one picture.
                let mark = 0.02 + 0.03 * CGFloat(frame)
                strokes.append(line([at(mark, 0.985), at(mark + 0.01, 0.985)], grey, width: brush.size))
                for stroke in strokes { cel.vector?.addStroke(stroke) }
                return cel
            }
        }
        canvasManager.layers[HideScene.gradedLayer].effect = .hsvShift(Effect.HSVShift(hueDegrees: 180))
        canvasManager.currentLayerIndex = HideScene.activeLayer
        canvasManager.currentFrame = 1
    }

    /// **TODO (121)'s first repro: a smart-shape line whose far end is off the canvas**, pending and
    /// adjustable, on a fresh document — `-uiTestSeedPendingLine`.
    ///
    /// The owner: *"If you make a line half inside the canvas half outside, make that into a smart
    /// shape, then try to move the node sitting outside the canvas, it does not let you."* The shape
    /// itself is the one thing a test cannot make the artist's way: a smart shape fires on the pen
    /// holding still, `ShapeHoldClock` measures that on `UITouch.timestamp`, and XCUITest's synthetic
    /// touch reports nothing while it is stationary (`PaintUITestCase.drawAndHoldShape` carries the
    /// measurement). So this calls the two verbs the hold and the lift call —
    /// `beginInteractiveShape` with the line the detector would hand it, then `endInteractiveShape` —
    /// and everything after, the handles, the preview ink and the drag the test makes, is the app's.
    ///
    /// A vertical line from the paper's upper middle to 6% of the paper above its top edge, so the
    /// far endpoint sits in the surround above the paper where a portrait iPad has room for it. The
    /// brush is widened to a sixty-fourth of the canvas so a pixel probe at fit zoom finds the ink.
    static func seedPendingLineIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedPendingLine"),
              let size = canvasManager.canvasSize else { return }
        let start = CGPoint(x: size.width * 0.5, y: size.height * 0.4)
        let end = CGPoint(x: size.width * 0.5, y: -size.height * 0.06)
        let samples = (0...24).map { step -> VectorSample in
            let t = CGFloat(step) / 24
            return VectorSample(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t,
                                pressure: 1)
        }
        seedPendingShape(ShapeGeometry(kind: .line, startPoint: start, endPoint: end), samples: samples,
                         into: canvasManager, size: size)
    }

    /// **TODO (151)'s smart-shape rotate knob: a rectangle, pending and adjustable, in the middle of a
    /// fresh document** — `-uiTestSeedPendingRectangle`. A line has no rotate knob, and a rectangle is
    /// the shape a test cannot make the artist's way for `-uiTestSeedPendingLine`'s reason. The drawn
    /// samples are the rectangle's own outline, which is what a pen drawing one would have left.
    static func seedPendingRectangleIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedPendingRectangle"),
              let size = canvasManager.canvasSize else { return }
        let rect = CGRect(x: size.width * 0.3, y: size.height * 0.4, width: size.width * 0.4,
                          height: size.height * 0.2)
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
                       CGPoint(x: rect.minX, y: rect.minY)]
        let samples = zip(corners, corners.dropFirst()).flatMap { from, to in
            (0..<24).map { step -> VectorSample in
                let t = CGFloat(step) / 24
                return VectorSample(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t,
                                    pressure: 1)
            }
        }
        seedPendingShape(ShapeGeometry(kind: .rectangle, startPoint: CGPoint(x: rect.minX, y: rect.minY),
                                       endPoint: CGPoint(x: rect.maxX, y: rect.maxY)),
                         samples: samples, into: canvasManager, size: size)
    }

    /// The two verbs the hold and the lift call, with the shape the detector would hand them — and a
    /// brush a sixty-fourth of the canvas wide, so a pixel probe at fit zoom finds the ink.
    private static func seedPendingShape(_ shape: ShapeGeometry, samples: [VectorSample],
                                         into canvasManager: CanvasManager, size: CGSize) {
        canvasManager.toolProfiles.brush.size = size.width / 64
        canvasManager.beginInteractiveShape(shape, samples: samples)
        canvasManager.endInteractiveShape()
    }

    /// **Two interpolated intervals of an L moving right** — `-uiTestSeedGuidedIntervals` (the name is
    /// from the old guide strokes, which TODO 40 step 4 removed; it is kept so the launch argument the
    /// UI tests pass does not move). Keyframes at frames 0, 8 and 16, an in-between generated onto
    /// each interval, the playhead on the second — five cels, four reference toggles and two
    /// Generates, stated through the artist's verbs. Left in interpolate mode on the second in-between.
    static func seedGuidedIntervalsIfRequested(into canvasManager: CanvasManager) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestSeedGuidedIntervals"),
              let size = canvasManager.canvasSize else { return }
        let layer = canvasManager.layers.count - 1
        let cels = (0..<5).map {
            Cel(id: UUID(), startFrame: $0 * 4, frameCount: 4, raster: .empty(size: size),
                vector: .empty(size: size))
        }
        canvasManager.layers[layer].cels = cels
        var brush = canvasManager.toolProfiles.brush.preset
        brush.size = size.height / 32
        // An L at each keyframe, moved right from one to the next — its two arms in two colours.
        func arm(_ from: CGPoint, _ to: CGPoint, _ colour: CodableColor) -> VectorStroke {
            VectorStroke(id: UUID(), brush: brush, color: colour, size: brush.size, opacity: 1,
                         samples: StrokeSamples([VectorSample(x: from.x, y: from.y, pressure: 1),
                                                 VectorSample(x: to.x, y: to.y, pressure: 1)],
                                                channels: .pressureOnly))
        }
        let black = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
        let red = CodableColor(red: 0.8, green: 0, blue: 0, alpha: 1)
        for (index, left) in [(0, 0.10), (2, 0.40), (4, 0.70)] {
            let corner = CGPoint(x: size.width * (left + 0.2), y: size.height * 0.30)
            cels[index].vector?.addStroke(arm(CGPoint(x: size.width * left, y: corner.y), corner, black))
            cels[index].vector?.addStroke(arm(corner, CGPoint(x: corner.x, y: corner.y + size.width * 0.2), red))
        }
        canvasManager.enterInterpolateMode()
        canvasManager.currentLayerIndex = layer
        func references(_ pair: [Cel]) {
            for cel in pair {
                canvasManager.toggleInterpolationReference(celID: cel.id, inLayer: canvasManager.layers[layer].id)
            }
        }
        references([cels[0], cels[2]])
        _ = canvasManager.interpolate(mode: .generate, layerIndex: layer, celIndex: 1)
        canvasManager.currentFrame = 4
        references([cels[0], cels[2]])   // swap the pair over to the second interval
        references([cels[2], cels[4]])
        _ = canvasManager.interpolate(mode: .generate, layerIndex: layer, celIndex: 3)
        canvasManager.currentFrame = 12
    }

    /// **One of the in-between bench scenes, generated** — `-uiTestSeedInbetween <scene>`, any of
    /// `InbetweenBenchScenes.names`: the pictures TODO 40's new engine is judged by (docs/INTERPOLATION_V2.md
    /// §7 and §12 R8), drawn from
    /// `InbetweenBenchScenes` (the same points `InbetweenEngineLogicTests` feeds the engine). The keys
    /// are on the drawing layer, one cel each at frames 0, 8 (and 16 for the cube); the in-between is
    /// one cel spanning the scene on a second vector layer, generated, with the playhead on it and the
    /// interpolate bar up. The keys' layer is hidden, so the canvas shows the in-between alone: the
    /// key under the playhead is otherwise drawn beneath it, which reads as a second drawing.
    static func seedInbetweenIfRequested(into canvasManager: CanvasManager) {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-uiTestSeedInbetween"), flag + 1 < arguments.count,
              let size = canvasManager.canvasSize,
              let lines = InbetweenBenchScenes.keys(arguments[flag + 1], canvas: size) else { return }
        var brush = canvasManager.toolProfiles.brush.preset
        brush.size = size.height / 96
        let black = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
        let keys = lines.map { key in
            key.map { points in
                VectorStroke(id: UUID(), brush: brush, color: black, size: brush.size, opacity: 1,
                             samples: StrokeSamples(points.map { VectorSample(x: $0.x, y: $0.y, pressure: 1) },
                                                    channels: .pressureOnly))
            }
        }
        canvasManager.addVectorLayer()
        let keyLayer = canvasManager.currentLayerIndex
        canvasManager.layers[keyLayer].cels = keys.enumerated().map { index, strokes in
            let cel = Cel(id: UUID(), startFrame: index * 8, frameCount: 8, raster: .empty(size: size),
                          vector: .empty(size: size))
            for s in strokes { cel.vector?.addStroke(s) }
            return cel
        }
        let keyLayerID = canvasManager.layers[keyLayer].id
        canvasManager.addVectorLayer()
        let target = canvasManager.currentLayerIndex
        canvasManager.layers[target].cels = [Cel(id: UUID(), startFrame: 0, frameCount: keys.count * 8,
                                                 raster: .empty(size: size), vector: .empty(size: size))]
        canvasManager.enterInterpolateMode()
        for cel in canvasManager.layers.first(where: { $0.id == keyLayerID })?.cels ?? [] {
            canvasManager.toggleInterpolationReference(celID: cel.id, inLayer: keyLayerID)
        }
        canvasManager.currentLayerIndex = target
        if arguments[flag + 1] != "smile" { _ = canvasManager.interpolate(mode: .generate, layerIndex: target, celIndex: 0) }
        if let keys = canvasManager.layers.firstIndex(where: { $0.id == keyLayerID }) {
            canvasManager.toggleLayerVisibility(layerIndex: keys)
        }
        canvasManager.currentFrame = 4
    }

    /// One flat frame in `DecodedFrame`'s own layout (BGRA, premultiplied, opaque) — the same
    /// construction `PaintSoftwareUITests/CanvasManagerTestSupport.swift`'s `writeGreyClip` uses for
    /// the logic tier, duplicated rather than shared because that file is test-only and this one
    /// ships in every configuration.
    private static func flatFrame(_ level: UInt8, side: Int) -> DecodedFrame {
        var pixels = Data(count: side * side * 4)
        pixels.withUnsafeMutableBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<(side * side) {
                base[i * 4] = level
                base[i * 4 + 1] = level
                base[i * 4 + 2] = level
                base[i * 4 + 3] = 255
            }
        }
        return DecodedFrame(width: side, height: side, pixels: pixels)
    }
}
