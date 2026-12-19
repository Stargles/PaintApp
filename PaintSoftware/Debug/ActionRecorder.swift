import UIKit
import SwiftUI
import Combine
import QuartzCore
import CryptoKit

/// Records what the artist actually did — every touch, every gesture-recognizer state change, every
/// model change it caused — into one greppable JSONL file the owner can hand back to us.
///
/// **Why this exists.** Debugging this app from the outside means an agent poking a simulator and
/// guessing; the runs are slow and most of them are void. The artist has the bug in their hands and
/// can reproduce it in four seconds. This turns those four seconds into a file with two readers in
/// mind, and the format is a compromise struck deliberately for both:
///
/// 1. **A human or agent diagnosing the bug.** Touches alone say nothing about *why* the canvas
///    stopped panning, so app internals are interleaved on the same clock: recognizer transitions,
///    what the canvas decided about its touches (`CanvasTouchCore`), tool/frame/layer changes, and the
///    canvas transform. Cause sits next to effect instead of being inferred.
/// 2. **Mechanical conversion into an XCUITest** (`tools/recording2xcuitest.py`). That is the reason
///    every touch is recorded against an **accessibility identifier plus a normalised offset inside
///    that element**, not against screen coordinates. Coordinates do not survive a different device,
///    a rotated canvas, or a relaid-out toolbar; `app.buttons["toolbar.selectButton"]` does.
///
/// **Two sinks, one event stream.** A *recording* — Actions → Record My Actions — writes everything,
/// every touch sample included, to a file. The **flight recorder** is on from the editor's first
/// appearance and writes nothing at all: it keeps only the cheap, low-rate events (touch-began and
/// -ended lines with the recognizers each began bound, recognizer transitions, the canvas's decisions,
/// model changes, presentations shown and dismissed) in a ring of the last ninety seconds, and puts the
/// ring on disk only when the canvas stops answering a hand (`CanvasTouchAudit`) or the owner picks
/// "Save Last 90 Seconds". The owner, on why a file-writing recorder could not simply be left on:
/// *"constantly recording my actions would produce way too much data space, so that is out of the
/// question."*
///
/// Rejected alternative: **screen recording plus a log**. It is what the owner has today in effect,
/// and it costs a human watching a video frame by frame trying to line "the canvas froze here" up
/// against a console. It also cannot be replayed: nothing in a video names the element that was
/// tapped. The file this writes converts to a test; a video never will.
///
/// Rejected alternative: **instrumenting each control** (a `.onTapGesture` beside every button, a
/// callback in every panel). It would have been a hundred edit sites across every view in the app,
/// each one a chance to change behaviour, and it would still have missed the canvas — where the
/// interesting bugs are. `sendEvent` is one edit site that sees all of them.
final class ActionRecorder: ObservableObject {
    static let shared = ActionRecorder()

    // MARK: - The drawing-path gates

    /// A recording is running. A plain stored `Bool`, deliberately **not** the `@Published
    /// isRecording` below: reading a `@Published` property goes through its property wrapper and drags
    /// `ObservableObject` into call sites like `StrokeGestureRecognizer.touchesMoved`, which run per
    /// touch sample.
    static var isCapturing = false

    /// The flight ring is on — from `startFlight`, i.e. the editor's first appearance, for the rest of
    /// the process.
    static var isFlying = false

    /// Runs `body` while either sink is on, handing it the recorder. Every low-rate hook in the app is
    /// written as `ActionRecorder.ifRecording { ... }`, a non-escaping closure, so when both are off
    /// the *arguments* — the interpolated strings, the point conversions — are never built.
    ///
    /// **What the flight recorder costs the drawing path**, which is what every one of these costs
    /// while it is on: every touch that begins or ends is sampled and the recognizers swept once after
    /// its dispatch (`WindowEventTap`). MEASURED in
    /// PERFORMANCE.md's flight-recorder entry — `PerfBaselineTests.testFlightRecorderCostOnAStroke`.
    @inline(__always)
    static func ifRecording(_ body: (ActionRecorder) -> Void) {
        guard isCapturing || isFlying else { return }
        body(shared)
    }

    /// Runs `body` only while a recording is running — for the hooks that fire per frame or per
    /// touch sample (`CanvasView.Coordinator.applyTransform`), which the ring must not carry: at 120
    /// Hz they would push ninety seconds of evidence out of it in under a minute.
    @inline(__always)
    static func ifRecordingInFull(_ body: (ActionRecorder) -> Void) {
        guard isCapturing else { return }
        body(shared)
    }

    // MARK: - Published state (UI only — never read from the drawing path)

    @Published private(set) var isRecording = false
    /// Events written so far. Refreshed **on the flush tick, not per event** — a `@Published` write
    /// per touch sample would re-run every SwiftUI body in the editor for each of them, which is the
    /// exact cost this app's architecture spends its comments avoiding (§5.2). The counter therefore
    /// lags by up to `flushInterval`; that is fine for "is it alive and going up".
    @Published private(set) var eventCount = 0
    /// Recording wall-clock length, refreshed on the same tick as `eventCount`.
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var recordings: [Recording] = []
    /// Surfaced in the Actions menu when something could not be set up — an unwritable Documents
    /// directory, or a window whose `sendEvent` could not be intercepted. Never fails silently: a
    /// recorder that quietly records nothing is worse than no recorder.
    @Published private(set) var problem: String?
    /// What the last flight save wrote, for a few seconds after it (`ActionRecorderIndicator`).
    @Published private(set) var flightNotice: String?

    // MARK: - Session state

    private var writer: RecordingWriter?
    /// Installed once, by whichever of `startFlight` and `start` runs first, and kept for as long as
    /// either sink is on.
    private var tap: WindowEventTap?
    private var tapReport: WindowEventTap.InstallReport?
    private var flushTimer: Timer?
    /// Monotonic (`CACurrentMediaTime`, i.e. uptime — unaffected by clock changes) start instant of
    /// the recording. Every `t` in a recording is seconds since this; every `t` in a flight dump is
    /// seconds since the dump's oldest event. `UITouch.timestamp` shares this time base, which is why
    /// touch events carry the *hardware* time rather than the time we got round to logging.
    private var startTime: CFTimeInterval = 0
    private var writtenEvents = 0

    /// The flight recorder's ninety seconds. Five thousand events is an order of magnitude over what a
    /// minute and a half of ordinary work produces, so in practice the window is the bound and the
    /// capacity only stops a burst from growing it.
    private var ring = FlightRing<(event: String, fields: [(String, JSONValue)])>(capacity: 5000, window: 90)
    /// Bumped by every ring append; `persistRing` writes only when it has moved since the last write.
    private var ringRevision = 0
    private var persistedRevision = -1
    private var ringPersistTimer: Timer?
    private var pendingCanvasFlight: DispatchWorkItem?
    /// A flight save owed to an error notice, and every notice raised while it waits.
    private var pendingNoticeFlight: DispatchWorkItem?
    private var pendingNoticeCodes: [String] = []
    /// The editor the flight ring is watching, for a dump's header. Updated on every `startFlight`,
    /// which each editor appearance calls.
    private var flightContext: (canvasSize: CGSize?, projectName: String) = (nil, "")

    private init() {}

    // MARK: - The tool in hand

    typealias ToolSettings = [(String, JSONValue)]

    /// What the editor says its active tool is set to — brush preset, size, pressure, opacity, and the Fill
    /// tool's Mend Gaps, Reach and Edge Overlap — **set by the editor and held weakly by the closure**, so
    /// the recorder still keeps no project alive. Read only on the touch hooks below, never per sample.
    ///
    /// A November 16 recording of a Fill that left a gap under a line carried no brush and no Fill
    /// setting at all, so the question that decided the whole report — which brush, how big, was Mend on —
    /// could not be answered from the file. Now it is the first thing in one.
    var toolSettingsProvider: (() -> ToolSettings)?
    /// The last settings written, as the line they make, so an unchanged tool writes nothing.
    private var lastToolSettings: String?

    /// Writes a `toolSettings` event when the tool's settings differ from the last one written — on
    /// recording start (`force`), and on every touch that begins or ends, which is how a slider or a
    /// preset pick reaches it: both are touches, and the change has landed by the time the finger lifts.
    func noteToolSettings(reason: String, force: Bool = false) {
        guard let fields = toolSettingsProvider?(), !fields.isEmpty else { return }
        let line = Self.line("toolSettings", fields, at: 0)
        guard force || line != lastToolSettings else { return }
        lastToolSettings = line
        emit("toolSettings", [("reason", .str(reason))] + fields)
    }

    /// The compact form a canvas touch-began carries, so a stroke or a fill can be read against its
    /// settings without searching back for the last change.
    static func compact(_ fields: ToolSettings) -> String {
        fields.map { key, value in
            switch value {
            case .str(let s): return "\(key)=\(s)"
            case .num(let n): return "\(key)=\(number(n))"
            case .int(let i): return "\(key)=\(i)"
            case .bool(let b): return "\(key)=\(b ? "on" : "off")"
            case .null: return "\(key)=nil"
            case .raw(let json): return "\(key)=\(json)"
            }
        }.joined(separator: " ")
    }

    // MARK: - The scene

    /// What the editor says its scene is — **set by the editor and held weakly by the closure**, as
    /// `toolSettingsProvider` is. Returns value copies only (`CanvasManager.sceneCapture`).
    var sceneProvider: (() -> SceneCapture?)?
    private func currentScene() -> SceneCapture? { sceneProvider?() ?? nil }
    private weak var watchedDocument: CanvasManager?
    private var edits: AnyCancellable?
    @Published private(set) var savingProjects = Set<URL>()
    private var sceneSubscription: AnyCancellable?
    /// Whether the last scene written had playback running — while it does, nothing is rebuilt: the frame
    /// moves a hundred times a second and the stack does not.
    private var sceneWasPlaying = false

    /// **Watches the editor's whole model, not a list of its properties.** Every `@Published` write on
    /// `CanvasManager` — the layers, the selection, a tool, the frame, anything added later — reaches
    /// `objectWillChange`, so a new property is watched the day it is declared. The sink is a flag check
    /// while no recording is running.
    func watchScene(of manager: CanvasManager) {
        if isRecording, watchedDocument !== manager { stop() }
        watchedDocument = manager
        sceneProvider = { [weak self, weak manager] in
            guard let manager else { return nil }
            if let self, Self.isCapturing {
                // The bar clears on a bake finishing, which publishes nothing: listened for here, and the
                // baker is replaced when the document or the render resolution is, so every capture asks.
                manager.observeBakes(self) { ActionRecorder.ifRecordingInFull { $0.sceneChanged("bake", parts: [.bake]) } }
            }
            return manager.sceneCapture()
        }
        sceneSubscription = manager.objectWillChange.sink { _ in
            ActionRecorder.ifRecordingInFull { $0.sceneChanged("model") }
        }
    }
    /// A fingerprint (hash and length) of the last text written per scene event key, so an event that did
    /// not change writes nothing. A hash rather than the text: a cel table is 100 KB on a big scene.
    private var lastSceneFingerprints: [String: SceneFingerprint] = [:]
    nonisolated private struct SceneFingerprint: Equatable { let hash: Int; let length: Int }
    private var sceneWork: DispatchWorkItem?
    private var sceneCauses: [String] = []
    private var scenePartsDue: Set<SceneCapture.Part> = []
    private var sceneFirstChange: CFTimeInterval = 0
    /// Bumped by `start` and `stop`: an answer built for an earlier recording is dropped, not written
    /// into the next one.
    private var sceneGeneration = 0
    private static let sceneQueue = DispatchQueue(label: "paintapp.actionrecorder.scene", qos: .utility)

    /// A change landing at most this many seconds after the one before it shares its snapshot. A slider
    /// drag is many changes a second; one snapshot per quarter second bounds the file and the work, and the
    /// last value always lands (the snapshot is taken when the window closes).
    static let sceneCoalesceInterval: TimeInterval = 0.25

    /// **The model changed in a way the scene records.** Called from the `didSet`s of the layer stack, the
    /// folders, the selection and the rest of the document, and from the edges of every touch (the tool in
    /// hand). A flag and a timer: nothing is built until the window closes. Recording only — the flight
    /// ring does not carry scene events; a dump writes the scene as it stands (`flightText`).
    func sceneChanged(_ cause: String, parts: Set<SceneCapture.Part> = SceneCapture.Part.all) {
        guard Self.isCapturing else { return }
        if !sceneCauses.contains(cause) { sceneCauses.append(cause) }
        scenePartsDue.formUnion(parts)
        guard sceneWork == nil else { return }
        sceneFirstChange = CACurrentMediaTime()
        let work = DispatchWorkItem { [weak self] in self?.captureSceneAsync() }
        sceneWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.sceneCoalesceInterval, execute: work)
    }

    /// Takes the scene on the main thread (value copies), builds its events on the utility queue, and
    /// writes the ones whose text changed back on the main thread, stamped with the first change's time.
    private func captureSceneAsync() {
        sceneWork = nil
        let causes = sceneCauses.joined(separator: ",")
        let parts = scenePartsDue
        sceneCauses = []
        scenePartsDue = []
        guard Self.isCapturing, let capture = currentScene() else { return }
        // While playing nothing is rebuilt except the bar, which is what stutters playback.
        var due = parts
        if capture.document.isPlaying, sceneWasPlaying {
            due.formIntersection([.bake])
            if due.isEmpty { return }
        }
        sceneWasPlaying = capture.document.isPlaying
        let generation = sceneGeneration
        let at = sceneFirstChange
        Self.sceneQueue.async {
            let events = capture.events(due)
            // Fingerprinted here too: the lines are as long as the cel tables and the undo stack.
            let fingerprints = events.map(Self.fingerprint)
            // The capture rides back to the main thread so the last reference to a layer the artist
            // just deleted is released there.
            DispatchQueue.main.async { [weak self] in
                withExtendedLifetime(capture) {}
                guard let self, generation == self.sceneGeneration else { return }
                self.commitScene(events, fingerprints: fingerprints, cause: causes, at: at, replacing: due)
            }
        }
    }

    /// Builds and writes the scene now, on the calling thread — the header's snapshot, the one `stop`
    /// owes the last change, and the tests.
    func recordSceneNow(cause: String) {
        guard Self.isCapturing, let capture = currentScene() else { return }
        sceneWork?.cancel()
        sceneWork = nil
        sceneCauses = []
        scenePartsDue = []
        let events = capture.events(SceneCapture.Part.all)
        commitScene(events, fingerprints: events.map(Self.fingerprint), cause: cause, at: CACurrentMediaTime(),
                    replacing: SceneCapture.Part.all)
    }

    nonisolated private static func fingerprint(_ event: SceneCapture.Event) -> SceneFingerprint {
        let text = line(event.name, event.fields, at: 0)
        return SceneFingerprint(hash: text.hashValue, length: text.utf8.count)
    }

    private func commitScene(_ events: [SceneCapture.Event], fingerprints: [SceneFingerprint], cause: String,
                             at time: CFTimeInterval, replacing parts: Set<SceneCapture.Part>) {
        guard Self.isCapturing else { return }
        for (event, fingerprint) in zip(events, fingerprints) {
            guard lastSceneFingerprints[event.key] != fingerprint else { continue }
            lastSceneFingerprints[event.key] = fingerprint
            emit(event.name, [("cause", .str(cause))] + event.fields, at: time, inRing: false)
        }
        // A layer that is gone has no cel table to compare against; if undo brings it back its table is
        // written again.
        if parts.contains(.stack) {
            let live = Set(events.map(\.key))
            for key in lastSceneFingerprints.keys
            where (key.hasPrefix("celTable:") || key.hasPrefix("elements:")) && !live.contains(key) {
                lastSceneFingerprints[key] = nil
            }
        }
    }

    // MARK: - The canvas, the machine and what the artist was told

    /// The canvas's own state as the compositor holds it — which picture is on screen, whether the frame
    /// shown is the current one's bake or a stale or live picture, and playback. Written when it changes;
    /// while playing, only the edges are (`playing` flips), because the frame moves a hundred times a
    /// second and `bakeCurrent` with it.
    struct CanvasState: Equatable {
        /// `SandwichPresentation.rawValue`: `off` (Core Animation's flat row of hosts), `rest` (the
        /// bake), `live` / `stroke` (the live pair), `moving` (a transform edit's bands).
        var presentation: String
        /// The picture on screen is the current frame's current picture (`shownIsCurrent`): the bake for
        /// `rest`, the live pair's key for `live`, always for `off`.
        var bakeCurrent: Bool
        /// The baker holds a clean bake of the current frame.
        var frameBaked: Bool
        var playing: Bool
    }
    private var lastCanvasState: CanvasState?

    func noteCanvasState(_ state: CanvasState, frame: Int) {
        if state.playing, lastCanvasState?.playing == true { return }
        guard state != lastCanvasState else { return }
        lastCanvasState = state
        emit("canvasState", [("presentation", .str(state.presentation)), ("bakeCurrent", .bool(state.bakeCurrent)),
                             ("frameBaked", .bool(state.frameBaked)), ("playing", .bool(state.playing)),
                             ("frame", .int(frame))])
    }

    private var lastMemory: (refusals: Int, evictions: Int)?
    private var pressureToken: MemoryPressure.Token?

    /// **A memory refusal or eviction since the last look** — sampled on the two-second tick, because a
    /// refusal can happen on any thread and the budget keeps the counts. `bySite` names where
    /// (`File:line/R1..R3`), cumulative since launch; the rest is the budget's state at that moment.
    private func noteMemory(force: Bool = false) {
        let budget = MemoryBudget.shared
        let now = (refusals: budget.refusals, evictions: budget.evictions)
        guard force || lastMemory.map({ $0 != now }) ?? true else { return }
        lastMemory = now
        emit("memory", [("refusals", .int(now.refusals)), ("evictions", .int(now.evictions)),
                        ("bySite", .str(budget.refusalSitesField)),
                        ("heldMiB", .int(budget.heldBytes >> 20)), ("budgetMiB", .int(budget.totalBytes >> 20)),
                        ("deviceAvailableMiB", .int(budget.deviceAvailableBytes >> 20)),
                        ("footprintMiB", .int(MemoryBudget.residentFootprintBytes() >> 20))], inRing: false)
    }

    /// **A banner the artist was shown**, with its words and whether it is a failure — every one, not
    /// only the failures. A failure also saves the flight ring a second later (below).
    func noticeShown(code: String, message: String, failure: Bool) {
        emit("notice", [("code", .str(code)), ("message", .str(message)), ("failure", .bool(failure))])
        guard failure else { return }
        pendingNoticeCodes.append(code)
        guard pendingNoticeFlight == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let codes = self.pendingNoticeCodes
            self.pendingNoticeFlight = nil
            self.pendingNoticeCodes = []
            self.saveFlight(trigger: "notice:" + codes.joined(separator: ","))
        }
        pendingNoticeFlight = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    // MARK: - The flight recorder

    /// Turns the flight ring on. Idempotent; called on every editor appearance so a dump names the
    /// project it came from. A window whose `sendEvent` cannot be intercepted still flies — the model
    /// events do not need the tap — and says so on `problem`.
    func startFlight(canvasSize: CGSize?, projectName: String) {
        if pendingCanvasFlight != nil, flightContext != (canvasSize, projectName) {
            saveFlight(trigger: "canvas")
        }
        flightContext = (canvasSize, projectName)
        guard !Self.isFlying else { return }
        ensureTap()
        Self.isFlying = true
        ringPersistTimer = Timer.scheduledTimer(withTimeInterval: Self.ringPersistInterval, repeats: true) { [weak self] _ in
            self?.persistRing()
        }
    }

    /// How often the ring is rewritten to `UncleanExitWatch.ringURL` while events keep arriving — the most
    /// a crash can cost off the end of its dump.
    static let ringPersistInterval: TimeInterval = 5

    /// **Keeps the last 90 s on disk so a kill cannot take them.** The main thread's whole share is one
    /// copy of the ring struct (copy-on-write, so the first append after it
    /// copies the storage) and the header; the window walk, the lines, the string and the atomic write run
    /// on the watch's serial utility queue. Skipped outright when nothing has been recorded since the last write.
    /// `completion` is for tests, called on that queue after the file is in place.
    func persistRing(to url: URL = UncleanExitWatch.standard.ringURL, completion: (() -> Void)? = nil) {
        guard Self.isFlying, ringRevision != persistedRevision else { completion?(); return }
        persistedRevision = ringRevision
        let now = CACurrentMediaTime()
        let snapshot = ring  // a copy-on-write reference: the walk below runs off main, on this frozen copy
        let header = Self.headerLine(canvasSize: flightContext.canvasSize, projectName: flightContext.projectName,
                                     tap: tapReport, url: url,
                                     flight: [("trigger", .str("crash-ring"))])
        let tool = toolSettingsProvider?() ?? []
        let capture = currentScene()
        UncleanExitWatch.queue.async {
            let entries = snapshot.elements(asOf: now)
            let base = entries.first?.time ?? now
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(Self.flightText(header: header, tool: tool, scene: capture?.events() ?? [], entries: entries,
                                      base: base).utf8)
                .write(to: url, options: .atomic)
            completion?()
            // Released on the main thread: the capture may hold the last reference to a deleted layer's texture.
            DispatchQueue.main.async { withExtendedLifetime(capture) {} }
        }
    }

    /// The reopen notice after an unclean end — the flight badge's own fading capsule, so the artist sees
    /// it wherever the app opens.
    func announceCrashReport() {
        let notice = "The app didn't close cleanly last time — a crash report was saved"
        refreshRecordings()
        withAnimation { flightNotice = notice }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard self?.flightNotice == notice else { return }
            withAnimation { self?.flightNotice = nil }
        }
    }

    /// A dump's text: the header, the tool and the scene **as they stand at the dump** (the ring's ninety
    /// seconds hold no scene events, and a stack that changed before them would otherwise be missing), then
    /// the ring.
    static func flightText(header: String, tool: ToolSettings, scene: [SceneCapture.Event] = [], entries: [(time: Double, element: (event: String, fields: [(String, JSONValue)]))],
                           base: Double) -> String {
        var text = header + "\n"
        if !tool.isEmpty { text += line("toolSettings", [("reason", .str("flight"))] + tool, at: 0) + "\n" }
        for event in scene { text += line(event.name, [("cause", .str("flight"))] + event.fields, at: 0) + "\n" }
        for entry in entries {
            text += line(entry.element.event, entry.element.fields, at: entry.time - base) + "\n"
        }
        return text
    }

    /// Puts the ring on disk as a recording of its own, `flight-<date>.jsonl`, beside the others in
    /// the Actions menu's list. `trigger` goes into the header: `"canvas"` when `CanvasTouchAudit` found
    /// the canvas not answering a hand, `"notice:<code>"` when an error notice appeared (`noticeShown`),
    /// `"manual"` for the menu row.
    ///
    /// The lines are built and written off the main thread — five thousand of them is milliseconds of
    /// string building. The list and the badge catch up when the file is on disk.
    @discardableResult
    func saveFlight(trigger: String) -> URL? {
        if trigger == "canvas" {
            pendingCanvasFlight?.cancel()
            pendingCanvasFlight = nil
        }
        let now = CACurrentMediaTime()
        let entries = ring.elements(asOf: now)
        let url: URL
        do {
            url = try Self.newRecordingURL(prefix: "flight")
        } catch {
            problem = "Couldn't create the recordings folder: \(error.localizedDescription)"
            return nil
        }
        let base = entries.first?.time ?? now
        let tool = toolSettingsProvider?() ?? []
        let capture = currentScene()
        let header = Self.headerLine(canvasSize: flightContext.canvasSize, projectName: flightContext.projectName,
                                     tap: tapReport, url: url,
                                     flight: [("trigger", .str(trigger)), ("events", .int(entries.count)),
                                              ("seconds", .num(now - base))])
        // A finding or a notice's recording is a diagnosis for us and nothing the artist can act on: only
        // the menu row's own save says so on screen.
        let notice = trigger == "manual" ? "Saved the last 90 s" : nil
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let text = Self.flightText(header: header, tool: tool, scene: capture?.events() ?? [], entries: entries,
                                       base: base)
            // Released on the main thread, as `persistRing`'s is.
            DispatchQueue.main.async { withExtendedLifetime(capture) {} }
            let written = FileManager.default.createFile(atPath: url.path, contents: Data(text.utf8))
            DispatchQueue.main.async {
                guard let self else { return }
                guard written else {
                    self.problem = "Couldn't write \(url.lastPathComponent)."
                    return
                }
                self.refreshRecordings()
                guard let notice else { return }
                self.flightNotice = notice
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                    if self?.flightNotice == notice { self?.flightNotice = nil }
                }
            }
        }
        return url
    }

    /// The canvas did not answer a hand (`CanvasTouchAudit`): writes what was found, and what else under
    /// the window was not at rest, and saves the ring a moment later, once the rest of the hand has lifted
    /// into it. Says nothing on screen.
    func canvasMissed(_ finding: CanvasTouchAudit.Finding, notAtRest: [String]) {
        var fields: [(String, JSONValue)]
        switch finding {
        case .unheard(let touch):
            fields = [("kind", .str("unheard")), ("touch", .int(touch))]
        case .held(let count):
            fields = [("kind", .str("held")), ("count", .int(count))]
        case .unmoved(let first, let second, let travel, let samples):
            fields = [("kind", .str("unmoved")), ("touch", .int(first)), ("partner", .int(second)),
                      ("travel", .num(travel)), ("samples", .int(samples))]
        }
        fields.append(("notAtRest", .str(notAtRest.joined(separator: "; "))))
        emit("canvasMiss", fields)
        guard pendingCanvasFlight == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.saveFlight(trigger: "canvas") }
        pendingCanvasFlight = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    // MARK: - Start / stop

    /// Begins a recording. `canvasSize` is only for the header — the recorder holds no reference to
    /// `CanvasManager`, so nothing here can keep a closed project alive.
    func start(canvasSize: CGSize?, projectName: String) {
        guard !isRecording, savingProjects.isEmpty else { return }
        problem = nil

        let url: URL
        do {
            url = try Self.newRecordingURL(prefix: "recording")
        } catch {
            problem = "Couldn't create the recordings folder: \(error.localizedDescription)"
            return
        }
        guard let writer = RecordingWriter(url: url) else {
            problem = "Couldn't open \(url.lastPathComponent) for writing."
            return
        }

        self.writer = writer
        startTime = CACurrentMediaTime()
        writtenEvents = 0
        eventCount = 0
        elapsed = 0

        // The tap goes in before the header is written so the header can report which window class
        // was actually intercepted — a detail that matters the day SwiftUI stops handing us a plain
        // `UIWindow` and the file arrives with no touches in it.
        ensureTap()
        tap?.recordsInFull = true

        writer.append(Self.headerLine(canvasSize: canvasSize, projectName: projectName, tap: tapReport, url: url))
        writtenEvents = 1
        if let manager = watchedDocument {
            savingProjects.insert(url)
            writer.onProjectFinished = { [weak self] complete in
                self?.savingProjects.remove(url)
                if !complete { self?.problem = "Recording incomplete. Some project edits couldn’t be saved." }
                self?.refreshRecordings()
            }
            MainActor.assumeIsolated { writer.record(manager, at: 0) }
            edits = manager.documentEdited.sink { [weak self, weak manager] in
                guard let self, let manager else { return }
                MainActor.assumeIsolated { self.writer?.record(manager, at: CACurrentMediaTime() - self.startTime) }
            }
        }

        // **The recording explains itself now, and that is a defect this closed rather than a
        // feature added.** Before 2026-09-09 a file said the playhead moved and nothing about what a
        // flip cost, so the owner's ~5 fps report was diagnosable only because `currentFrame`
        // happens to be a logged model key — and two passes then argued about which of four
        // candidate costs it was, on a Mac, and shipped a fix worth nothing on the device
        // (PERFORMANCE.md §17.1). `PlaybackTrace` times the main thread whether or not the code
        // doing the work is instrumented, and `tick` writes a window of it every two seconds.
        //
        // `assumeIsolated` for `tick`'s reason two screens down: `start` is reached from the Actions
        // menu and is main-thread by construction, but this type is compiled a second time into
        // `PaintSoftwareUITests` where that is not inferred, and `PlaybackTrace`'s observers are
        // `@MainActor` because a runloop observer added off the main loop watches the wrong loop.
        MainActor.assumeIsolated { PlaybackTrace.shared.start() }

        // Recording is live from here: the gate flips only once both the writer and the tap are up,
        // so a hook can never fire into a nil writer.
        Self.isCapturing = true
        isRecording = true
        noteToolSettings(reason: "start", force: true)
        // The scene at the header: every layer, the selection, the editor and tools, the memory the
        // machine has, from the first line — a recording is read without asking the artist anything.
        sceneGeneration &+= 1
        sceneWasPlaying = false
        lastSceneFingerprints = [:]
        lastCanvasState = nil
        lastMemory = nil
        recordSceneNow(cause: "start")
        noteMemory(force: true)
        pressureToken = MemoryPressure.register("ActionRecorder") { level in
            DispatchQueue.main.async {
                ActionRecorder.ifRecordingInFull { $0.emit("memoryPressure", [("level", .str("\(level)"))], inRing: false) }
            }
        }

        // Runloop-mode `.common` so the timer keeps ticking while a scroll or a drag is tracking;
        // the default mode would stall exactly during the gestures being recorded.
        let timer = Timer(timeInterval: Self.flushInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        flushTimer = timer
    }

    func stop() {
        guard isRecording else { return }
        // The last window before the summary line, so nothing between the final flush and the stop
        // is lost — that is usually the moment the artist stopped recording *because* of.
        writeMainThreadWindow()
        // The change nobody has written yet, so the last line of the stack is the stack at the stop.
        recordSceneNow(cause: "stop")
        noteMemory()
        sceneGeneration &+= 1
        pressureToken = nil
        MainActor.assumeIsolated { PlaybackTrace.shared.stop() }
        emit("recordingStopped", [("events", .int(writtenEvents + 1)), ("seconds", .num(CACurrentMediaTime() - startTime)),
                                  ("projectRevisions", .int(writer?.requestedRevisions ?? 0))],
             inRing: false)

        // Gate after the last line: every hook in the app stops reaching the file before anything is
        // torn down, so a touch already in flight cannot reach a half-closed writer.
        Self.isCapturing = false
        isRecording = false

        flushTimer?.invalidate()
        flushTimer = nil
        if Self.isFlying {
            tap?.recordsInFull = false
        } else {
            tap?.uninstall()
            tap = nil
            tapReport = nil
        }
        edits = nil
        writer?.close()
        writer = nil

        eventCount = writtenEvents
        elapsed = 0
        refreshRecordings()
    }

    /// Installs the window tap if it is not already in. A window the tap could not intercept is said
    /// out loud on `problem`, once: the model events still flow, the touches do not.
    private func ensureTap() {
        guard tap == nil else { return }
        let tap = WindowEventTap()
        let report = tap.install()
        self.tap = tap
        tapReport = report
        if report.interceptedClass == nil {
            problem = "Touches are NOT being recorded — \(report.note). App state still is."
        }
    }

    /// Flush cadence, and the cadence at which the UI counter catches up. Two seconds is a
    /// deliberate compromise: long enough that a 20 Hz stroke costs one write instead of sixty, short
    /// enough that a crash mid-repro — which is one of the things worth recording — loses at most two
    /// seconds off the end of the file. JSONL is what makes that loss survivable: the truncated file
    /// is still valid up to its last newline.
    private static let flushInterval: TimeInterval = 2

    private func tick() {
        guard isRecording else { return }
        writeMainThreadWindow()
        noteMemory()
        // A stroke lands in place and a bar can sit unchanged: look again, and write only what differs.
        sceneChanged("tick")
        writer?.flush()
        eventCount = writtenEvents
        elapsed = CACurrentMediaTime() - startTime
        // Layers come and go mid-recording, and each new one brings a `StrokeGestureRecognizer` that
        // has to be watched. Re-scanning here rather than per event keeps the discovery walk off the
        // drawing path entirely — the cost is that a recognizer created mid-recording is unwatched
        // for up to `flushInterval`, which is invisible next to a human's reaction time.
        tap?.rescanRecognizers()
    }

    /// **One line per two seconds saying where the main thread went**, which is the half of a
    /// recording that used to be missing entirely.
    ///
    /// `busy` is the denominator — everything the main thread did between two runloop waits, whether
    /// or not this app wrote it — and `ca` is Core Animation's own commit, measured rather than
    /// inferred. The named phases follow, largest first, each as `total/max` milliseconds with the
    /// count and how many of them were on the main thread; a phase whose `onMain` is 0 is off the
    /// display path and is there for scale. `ringHit`/`ringMiss` say whether playback read a decoded
    /// frame or decoded one, and `vectorRasterize` being present at all during playback says the
    /// canvas is not showing the bake.
    ///
    /// Only phases the window actually saw are written, so an idle two seconds is a short line and a
    /// still canvas writes almost nothing.
    private func writeMainThreadWindow() {
        let window = PlaybackTrace.shared.drainWindow()
        for picture in window.undoPictures {
            emit("undoBaseAssigned", [
                ("layerID", .str(picture.target.layerID.uuidString)),
                ("celID", .str(picture.target.celID.uuidString)),
                ("documentVersion", .int(picture.target.documentVersion)),
                ("source", .str(picture.source.rawValue)),
                ("pressAt", .num(picture.pressAt - startTime)),
                ("baseAssignedAt", .num(picture.assignedAt - startTime)),
                ("pressToRestoreMs", .num(picture.pressToRestoreMs)),
                ("pressToBaseMs", .num(picture.pressToBaseMs))
            ], inRing: false)
        }
        for stall in MainThreadStallSampler.shared.drain() {
            emit("mainStall", [
                ("at", .num(stall.start - startTime)),
                ("ms", .num(stall.ms)),
                ("cpuMs", .num(stall.cpuMs)),
                ("samples", .int(stall.samples)),
                ("app", .str(stall.appFrames.map { "\($0.frame) x\($0.count)" }.joined(separator: " | "))),
                ("leaf", .str(stall.leafFrames.map { "\($0.frame) x\($0.count)" }.joined(separator: " | "))),
                ("stack", .str(stall.stack.joined(separator: " < ")))
            ], inRing: false)
        }
        guard !window.phases.isEmpty else { return }
        var fields: [(String, JSONValue)] = []
        // **Main-thread rows first, then off-main ones**, each largest first. Ranked together, five
        // seconds of bake on its own queue pushed every main-thread row but the run-loop totals out of
        // the eight a line keeps — the line hid exactly the rows it exists to show.
        let onMain = window.phases.filter { $0.onMainCount > 0 }
        let offMain = window.phases.filter { $0.onMainCount == 0 }
        for phase in (onMain.prefix(8) + offMain.prefix(5)) {
            var text = "\(Self.number(CGFloat(phase.totalMs)))/\(Self.number(CGFloat(phase.maxMs)))ms"
                + " n=\(phase.count) main=\(phase.onMainCount)"
            if phase.phase == PlaybackTrace.Phase.mainBusy.rawValue {
                text += " cpu=\(Self.number(CGFloat(window.mainCpu.totalMs)))/\(Self.number(CGFloat(window.mainCpu.longestPassMs)))ms"
            }
            fields.append((phase.phase, .str(text)))
        }
        if window.ringHits + window.ringMisses > 0 {
            fields.append(("ringHit", .int(window.ringHits)))
            fields.append(("ringMiss", .int(window.ringMisses)))
        }
        emit("mainThread", fields, inRing: false)
    }

    // MARK: - Event emitters
    //
    // Every one of these is called from inside `ifRecording`, so none of them needs its own guard —
    // and none of them may be made cheap-to-call-always, because that is what would put string
    // building back on the drawing path.

    /// The "Rasterize this block?" alert (a view's own `@State`, so told to the recorder rather than
    /// reflected): `asked`, `cancelled` or `rasterized`, with the drop it is about.
    func rasterizePrompt(_ answer: String, _ drop: CanvasManager.CelDropRequest) {
        model("rasterizeBlockPrompt", "\(answer) cel=\(drop.celID) from=\(drop.sourceLayerID) to=\(drop.targetLayerID) frame=\(drop.startFrame)")
    }

    func model(_ key: String, _ value: String) {
        emit("model", [("key", .str(key)), ("value", .str(value))])
    }

    /// **One step of a vector layer's lift-to-base handoff** — the stroke's ink held over the base at
    /// lift, retired when a base containing it is installed, or dropped for a reason. `revision` is the
    /// content revision the step is about (`CelContentRevisions`), `held` how many pictures are still
    /// held after it, and `detail` which base or which reason. A stroke that blinks off at lift shows
    /// here as a `retired`/`dropped` whose time is before the `base` line that covers its revision.
    func inkHandoff(_ step: String, layer: UUID?, revision: Int, held: Int, detail: String) {
        emit("ink", [("step", .str(step)), ("layer", .str(layer.map { String($0.uuidString.prefix(8)) } ?? "none")),
                     ("rev", .int(revision)), ("held", .int(held)), ("detail", .str(detail))])
    }

    /// A gesture recognizer changed state. **The single most valuable signal in the file**: the bug
    /// this was built for is the canvas transform recognizers waiting forever on a stroke recognizer
    /// that never reaches a terminal state, and that is only visible as an absence — a `.began` with
    /// no `.ended`/`.failed`/`.cancelled` after it. `source` says how we noticed (see
    /// `WindowEventTap.sweepRecognizerStates`), because the three routes have different blind spots
    /// and knowing which one caught a transition tells you whether the ordering is exact.
    func recognizer(_ name: String, object: ObjectIdentifier, from: UIGestureRecognizer.State, to: UIGestureRecognizer.State,
                    source: String) {
        emit("recognizer", Self.recognizerFields(name: name, object: object, from: from, to: to, source: source))
    }

    static func recognizerFields(name: String, object: ObjectIdentifier, from: UIGestureRecognizer.State,
                                 to: UIGestureRecognizer.State, source: String) -> [(String, JSONValue)] {
        [
            ("name", .str(name)),
            ("obj", .str(shortObject(object))),
            ("from", .str(stateName(from))),
            ("to", .str(stateName(to))),
            ("src", .str(source))
        ]
    }

    /// Recording only — see `ifRecordingInFull`.
    func transform(committedScale: CGFloat, committedRotation: CGFloat, committedOffset: CGSize,
                   liveScale: CGFloat, liveRotation: CGFloat, liveOffset: CGSize,
                   appliedScale: CGFloat, appliedRotation: CGFloat, appliedOffset: CGSize) {
        emit("transform", [
            ("scale", .num(appliedScale)), ("rot", .num(appliedRotation)),
            ("dx", .num(appliedOffset.width)), ("dy", .num(appliedOffset.height)),
            ("cScale", .num(committedScale)), ("cRot", .num(committedRotation)),
            ("cdx", .num(committedOffset.width)), ("cdy", .num(committedOffset.height)),
            ("lScale", .num(liveScale)), ("lRot", .num(liveRotation)),
            ("ldx", .num(liveOffset.width)), ("ldy", .num(liveOffset.height))
        ], inRing: false)
    }

    /// One touch sample. Field order is fixed and put the replay-relevant fields first on purpose:
    /// the file is read by eye as often as by a parser, and `phase`/`type`/`target` are what a human
    /// scans for. The ring takes began/ended/cancelled only; a `.moved` sample exists at all only
    /// while a recording is running (`WindowEventTap.recordsInFull`).
    func touch(_ s: TouchSample) {
        emit("touch", Self.touchFields(s), at: s.time, inRing: s.phase != "moved")
        // The tool's settings: written when they changed, at the edges of a touch only — a touch that
        // only began on a slider has not changed it yet, and the one that lifts has.
        guard s.phase == "began" || s.phase == "ended" else { return }
        noteToolSettings(reason: s.phase == "began" ? "touch-began" : "touch-ended")
        // The editor and tools, whose changes land at the edge of the touch that made them.
        sceneChanged("touch", parts: [.editor])
        if s.phase == "began", s.target == "canvas.host", let fields = toolSettingsProvider?(), !fields.isEmpty {
            emit("toolAtTouch", [("touch", .int(s.touchID)), ("settings", .str(Self.compact(fields)))], at: s.time)
        }
    }

    /// A touch line's fields, in file order. `touch` numbers the sequence and `uid` is the `UITouch`
    /// object (`TouchSample.object`), so a touch UIKit hands back for a replacement reads as a new
    /// `touch` with the same `uid`.
    static func touchFields(_ s: TouchSample) -> [(String, JSONValue)] {
        var fields: [(String, JSONValue)] = [
            ("phase", .str(s.phase)),
            ("type", .str(s.type)),
            ("touch", .int(s.touchID)),
            ("uid", .str(shortObject(s.object))),
            ("target", s.target.map { JSONValue.str($0) } ?? .null),
            ("role", .str(s.role)),
            ("nx", .num(s.normalized.x)), ("ny", .num(s.normalized.y)),
            ("depth", .int(s.depth)),
            ("via", .str(s.resolution)),
            ("hitClass", .str(s.hitClass)),
            ("targetClass", .str(s.targetClass)),
            ("wx", .num(s.window.x)), ("wy", .num(s.window.y)),
            ("wnx", .num(s.windowNormalized.x)), ("wny", .num(s.windowNormalized.y)),
            ("down", .int(s.concurrent))
        ]
        if let label = s.label, !label.isEmpty { fields.append(("label", .str(label))) }
        // Pencil geometry, always, for `.pencil` touches. `.pencil` vs `.direct` is load-bearing for
        // the bugs being chased (pencil-only mode gating a finger out, palm rejection racing a
        // stroke), and it is also the one thing XCUITest flatly cannot replay — the converter has to
        // shout about it rather than silently emit a finger tap, which is why it is never elided.
        if s.isPencil {
            fields.append(("force", .num(s.force)))
            fields.append(("maxForce", .num(s.maxForce)))
            fields.append(("altitude", .num(s.altitude)))
            fields.append(("azimuth", .num(s.azimuth)))
        }
        if let dropped = s.coalescedAway, dropped > 0 {
            fields.append(("skipped", .int(dropped)))
        }
        if let moves = s.moves { fields.append(("moves", .int(moves))) }
        // `.began` only, and the two that settle "was this touch ever offered to a recognizer".
        // Written as a count plus a joined list rather than a JSON array so a reader can `grep gr:0`
        // for the interesting case without a parser. See `TouchSample.boundRecognizers`.
        if let viewClass = s.touchViewClass { fields.append(("touchView", .str(viewClass))) }
        if let bound = s.boundRecognizers {
            fields.append(("gr", .int(bound.count)))
            fields.append(("grNames", .str(bound.joined(separator: ","))))
        }
        return fields
    }

    /// The name a recognizer is known by in the file.
    func nameFor(_ recognizer: UIGestureRecognizer) -> String {
        WindowEventTap.name(of: recognizer)
    }

    /// A free-text marker, for the refusals and outcomes nothing else names.
    func note(_ text: String) {
        emit("note", [("text", .str(text))])
    }

    /// **The one sink.** A recording gets every event as a line; the ring gets the event itself, and
    /// the line is only ever built if the ring is saved — so the flight recorder's cost per event is
    /// an array append, not string building.
    private func emit(_ event: String, _ fields: [(String, JSONValue)],
                      at time: CFTimeInterval = CACurrentMediaTime(), inRing: Bool = true) {
        if Self.isCapturing {
            writtenEvents += 1
            writer?.append(Self.line(event, fields, at: time - startTime))
        }
        if Self.isFlying, inRing {
            ring.append((event, fields), at: time)
            ringRevision &+= 1
        }
    }

    // MARK: - Line building
    //
    // Hand-built rather than `JSONEncoder`/`JSONSerialization`, for three reasons that all matter
    // here: field order is stable (so `grep`, `diff` and a human's eye all work on the file),
    // there is no per-event `Encodable` boxing or dictionary allocation on the drawing path, and
    // floats are emitted rounded rather than as 17 significant digits of noise.

    nonisolated enum JSONValue {
        case str(String)
        case num(CGFloat)
        case int(Int)
        case bool(Bool)
        case null
        /// JSON text written verbatim — a value already built as JSON (`SceneReflection`), so the scene's
        /// arrays and objects need no second encoder here. Never user text: only the reflection's output.
        case raw(String)
    }

    nonisolated static func line(_ event: String, _ fields: [(String, JSONValue)], at t: Double) -> String {
        var out = "{\"t\":"
        out += Self.number(CGFloat(t))
        out += ",\"event\":\""
        out += event
        out += "\""
        for (key, value) in fields {
            out += ",\""
            out += key
            out += "\":"
            switch value {
            case .str(let s): out += "\"" + Self.escape(s) + "\""
            case .num(let n): out += Self.number(n)
            case .int(let i): out += String(i)
            case .bool(let b): out += b ? "true" : "false"
            case .null: out += "null"
            case .raw(let json): out += json
            }
        }
        out += "}"
        return out
    }

    /// Two decimal places, and finite. Two is enough to place a touch inside a 44 pt hit target and
    /// to see a scale settle; more turns every line into unreadable float dust. Non-finite values are
    /// coerced to 0 rather than emitted — `NaN` is not valid JSON and would break the parser on the
    /// far end, which is the one failure mode a debugging artefact must not have.
    nonisolated static func number(_ value: CGFloat) -> String {
        guard value.isFinite else { return "0" }
        let rounded = (Double(value) * 100).rounded() / 100
        return rounded == rounded.rounded() && abs(rounded) < 1e15
            ? String(Int(rounded))
            : String(rounded)
    }

    nonisolated static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count + 2)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }

    /// A short, stable handle for an object — enough to tell two recognizers of the same class apart
    /// across the whole file, without printing a raw pointer that reads as a security smell and means
    /// nothing to a reader.
    static func shortObject(_ id: ObjectIdentifier) -> String {
        String(UInt(bitPattern: id.hashValue) & 0xFFFFFF, radix: 16)
    }

    static func stateName(_ state: UIGestureRecognizer.State) -> String {
        switch state {
        case .possible: return "possible"
        case .began: return "began"
        case .changed: return "changed"
        case .ended: return "ended"      // == .recognized
        case .cancelled: return "cancelled"
        case .failed: return "failed"
        @unknown default: return "state\(state.rawValue)"
        }
    }

    // MARK: - Header

    /// The first line of a file. `flight` is present only on a flight dump — its trigger, how many
    /// events and how many seconds the ring held — and its absence is what says a file is a recording.
    static func headerLine(canvasSize: CGSize?, projectName: String, tap: WindowEventTap.InstallReport?,
                           url: URL, flight: [(String, JSONValue)] = []) -> String {
        var fields: [(String, JSONValue)] = [
            ("schema", .int(1)),
            ("app", .str(AppVersion.versionString)),
            ("build", .str(buildDateString())),
            // The commit this binary was built from, stamped into the built Info.plist by
            // `tools/stamp-build.sh` (a trailing `+` is uncommitted changes). The header said
            // "unavailable" for months while `app` carried the same sha.
            ("git", .str(AppVersion.commit)),
            ("device", .str(deviceModelIdentifier())),
            ("os", .str(UIDevice.current.systemVersion)),
            ("project", .str(projectName)),
            ("file", .str(url.lastPathComponent)),
            ("startedAt", .str(ISO8601DateFormatter().string(from: Date()))),
            ("mode", .str(flight.isEmpty ? "recording" : "flight"))
        ] + flight
        // What the machine is, so a memory refusal or a slow frame can be read against it: physical memory,
        // the limit the app runs under (jetsam), the budget derived from it, and the cores.
        fields.append(("physicalMemoryMiB", .int(Int(ProcessInfo.processInfo.physicalMemory >> 20))))
        fields.append(("appLimitMiB", .int(MemoryBudget.appLimitBytes >> 20)))
        fields.append(("memoryBudgetMiB", .int(MemoryBudget.deviceTotalBytes >> 20)))
        fields.append(("cores", .int(ProcessInfo.processInfo.activeProcessorCount)))
        if let canvasSize {
            fields.append(("canvasW", .num(canvasSize.width)))
            fields.append(("canvasH", .num(canvasSize.height)))
        }
        if let window = WindowEventTap.activeWindow() {
            fields.append(("windowW", .num(window.bounds.width)))
            fields.append(("windowH", .num(window.bounds.height)))
            fields.append(("scale", .num(window.screen.scale)))
        }
        fields.append(("windowClass", .str(tap?.originalClass ?? "none")))
        fields.append(("touchCapture", .str(tap.map { $0.interceptedClass == nil ? "OFF — \($0.note)" : "on" }
                                            ?? "OFF — no tap installed")))
        return line("header", fields, at: 0)
    }

    /// The executable's own modification date — the closest thing to a build stamp available without
    /// a build phase. Enough to answer "is this recording from the build I shipped them?".
    private static func buildDateString() -> String {
        guard let exe = Bundle.main.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: exe.path),
              let date = attrs[.modificationDate] as? Date else { return "unknown" }
        return ISO8601DateFormatter().string(from: date)
    }

    /// `iPad12,1` rather than "iPad" — `UIDevice.model` cannot tell a 9th-generation iPad from an
    /// M4 Pro, and the difference decides whether a 120 Hz pencil rate is even possible.
    private static func deviceModelIdentifier() -> String {
        #if targetEnvironment(simulator)
        let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "unknown"
        return "Simulator/\(simulated)"
        #else
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { raw -> String in
            let bytes = raw.prefix(while: { $0 != 0 })
            return String(decoding: bytes, as: UTF8.self)
        }
        return machine.isEmpty ? UIDevice.current.model : machine
        #endif
    }

    // MARK: - Files on disk

    /// One recording on disk, for the Actions-menu list.
    struct Recording: Identifiable, Hashable {
        let url: URL
        let size: Int
        let created: Date
        var id: URL { url }
        var name: String { url.lastPathComponent }
        var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
    }

    /// `Documents/Recordings/`. A subfolder rather than loose files in `Documents`: the app's own
    /// projects live in `Documents` too (see `ProjectBackupManager.rootDirectory`), and with
    /// `UIFileSharingEnabled` on, the artist now *sees* that folder in Files.app. Recordings mixed in
    /// with their artwork would be an invitation to delete the wrong thing.
    static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Recordings", isDirectory: true)
    }

    /// `<prefix>-yyyyMMdd-HHmmss-<UUID>.jsonl` — `recording-` for Record My Actions, `flight-` for the flight
    /// recorder, so the list says which is which at a glance.
    private static func newRecordingURL(prefix: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(recordingFilename(prefix: prefix))
    }

    static func recordingFilename(prefix: String, at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(prefix)-\(formatter.string(from: date))-\(UUID().uuidString).jsonl"
    }

    func refreshRecordings() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: Self.directory,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
            options: [.skipsHiddenFiles])) ?? []
        recordings = urls
            .filter { $0.pathExtension == "jsonl" }
            .compactMap { url in
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
                return Recording(url: url,
                                 size: values?.fileSize ?? 0,
                                 created: values?.creationDate ?? .distantPast)
            }
            .sorted { $0.created > $1.created }
    }

    func delete(_ recording: Recording) {
        try? FileManager.default.removeItem(at: recording.url)
        refreshRecordings()
    }
}

// MARK: - The writer

/// Buffers JSONL lines in memory and writes them out in batches on a background queue.
///
/// **Nothing here touches the filesystem on the drawing path.** A three-second stroke at the
/// coalesced 20 Hz is roughly sixty lines; writing each one would be sixty `write(2)` calls
/// interleaved with brush stamping, on the one path this whole app is built to keep clear (see
/// CLAUDE.md and the §5.2 sandwich comments in `CanvasView`). Instead each event appends UTF-8 bytes
/// to an in-memory `Data` — no syscall, no allocation beyond the buffer's amortised growth — and the
/// buffer is handed to a serial queue when it passes `flushThreshold` or when the two-second timer
/// fires, whichever comes first.
///
/// Rejected alternative: writing straight through with `FileHandle.write` and letting the kernel's
/// page cache absorb it. It very nearly works, and it fails exactly where it matters — the write is
/// still a syscall with an unbounded tail latency, and a 30 ms hitch during a stroke would show up in
/// the recording as a gap in the very data being recorded, making the recorder a source of the
/// symptom it exists to explain.
private final class RecordingWriter {
    private let handle: FileHandle
    private let queue = DispatchQueue(label: "paintapp.actionrecorder.write", qos: .utility)
    private var buffer = Data(capacity: 64 * 1024)

    /// 32 KB is about two minutes of idle app-state events, or about twenty seconds of continuous
    /// drawing at the coalesced rate — so in practice the timer is what flushes, and this is the
    /// backstop that keeps a frantic repro from growing the buffer without bound.
    private static let flushThreshold = 32 * 1024

    init?(url: URL) {
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else { return nil }
        self.handle = handle
    }

    func append(_ line: String) {
        buffer.append(contentsOf: line.utf8)
        buffer.append(0x0A)
        if buffer.count >= Self.flushThreshold { flush() }
    }

    func flush() {
        guard !buffer.isEmpty else { return }
        let payload = buffer
        buffer.removeAll(keepingCapacity: true)
        queue.async { [handle, project] in
            do { try handle.write(contentsOf: payload) }
            catch { project.fail(handle) }
        }
    }

    var onProjectFinished: ((Bool) -> Void)?
    private let project = RecordedProject()
    // Never wait for a save or retain an unbounded history of document versions. If a burst
    // outruns the writer, keep the usable prefix and mark the first missing edit explicitly.
    private let slots = DispatchSemaphore(value: 4)
    private var overflow = false
    private(set) var requestedRevisions = 0

    @MainActor
    func record(_ manager: CanvasManager, at time: Double) {
        requestedRevisions += 1
        guard !overflow else { return }
        flush()
        guard slots.wait(timeout: .now()) == .success else {
            overflow = true
            queue.async { [project, handle] in project.fail(handle, at: time) }
            return
        }
        let delta = ProjectStore.recordingDelta(manager, ledger: project.ledger)
        queue.async { [project, handle, slots] in
            defer { slots.signal() }
            autoreleasepool { project.append(delta, to: handle, at: time) }
        }
    }

    func close() {
        flush()
        queue.async { [handle, project, onProjectFinished] in
            do { try handle.synchronize() }
            catch { project.fail(handle) }
            var closed = false
            do { try handle.close(); closed = true }
            catch { project.fail(handle) }
            if let onProjectFinished {
                let complete = closed && !project.failed
                DispatchQueue.main.async { onProjectFinished(complete) }
            }
        }
    }
}

/// Confined to the JSONL writer queue. A revision is committed only after all its files are
/// present. The receiver needs one package on disk and one chunk in memory, even for a movie.
private final class RecordedProject: @unchecked Sendable {
    let ledger = ProjectStore.PackageLedger()
    private(set) var failed = false
    private var revision = 0
    private var hashes = [String: String]()
    private var remaining: Int64?

    func fail(_ output: FileHandle, at time: Double = 0) {
        guard !failed else { return }
        failed = true
        let row = ActionRecorder.line("projectIncomplete", [("revision", .int(revision))], at: time)
        try? output.write(contentsOf: Data((row + "\n").utf8))
    }

    func append(_ delta: ProjectStore.RecordingDelta, to output: FileHandle, at time: Double) {
        guard !failed else { return }
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: stage) }
        do {
            if remaining == nil {
                let volume = try fm.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
                remaining = Int64(volume.volumeAvailableCapacity ?? 0) / 8
            }
            let inherited = try delta(stage, hashes.keys)
            var next = hashes.filter { inherited.contains($0.key) }
            var changed = [String: String]()
            func write(_ event: String, _ fields: [(String, ActionRecorder.JSONValue)]) throws {
                let line = ActionRecorder.line(event, [("revision", .int(revision))] + fields, at: time)
                let data = Data((line + "\n").utf8)
                guard let budget = remaining, budget >= data.count else { throw CocoaError(.fileWriteOutOfSpace) }
                try output.write(contentsOf: data)
                remaining = budget - Int64(data.count)
            }
            for path in try fm.subpathsOfDirectory(atPath: stage.path) {
                let url = stage.appendingPathComponent(path)
                if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true { continue }
                let input = try FileHandle(forReadingFrom: url)
                defer { try? input.close() }
                var hash = SHA256()
                while let chunk = try input.read(upToCount: 65536), !chunk.isEmpty { hash.update(data: chunk) }
                let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
                next[path] = digest
                guard hashes[path] != digest else { continue }
                changed[path] = digest
                try input.seek(toOffset: 0)
                var offset = 0
                repeat {
                    let chunk = try input.read(upToCount: 65536) ?? Data()
                    if chunk.isEmpty && offset > 0 { break }
                    try write("projectChunk", [("path", .str(path)), ("offset", .int(offset)),
                        ("bytes", .raw("\"\(chunk.base64EncodedString())\""))])
                    offset += chunk.count
                } while offset > 0
            }
            guard inherited.isSubset(of: next.keys) else { throw CocoaError(.fileReadNoSuchFile) }
            let removed = hashes.keys.filter { next[$0] == nil }
            let encoder = JSONEncoder()
            try write("projectRevision", [
                ("files", .raw(String(decoding: try encoder.encode(changed), as: UTF8.self))),
                ("removed", .raw(String(decoding: try encoder.encode(removed), as: UTF8.self)))])
            hashes = next
            revision += 1
        } catch {
            fail(output, at: time)
        }
    }
}


// MARK: - What the editor reports of the tool in hand

extension CanvasManager {
    /// **The active tool's settings, as a recording writes them.** A stroke tool: the preset by name, size
    /// as the toolbar shows it (a percentage of the canvas's shorter side) and in canvas pixels, opacity,
    /// the pressure and every other modulation row, stabilisation and spacing. The Fill tool: its type,
    /// Mend Gaps on or off with Reach, Edge Overlap, Gap Closing, Threshold, which layers are its
    /// references, and the layer it lands on. Strings for the numbers, so a 0.02% brush is not rounded to 0.
    func recorderToolSettings() -> ActionRecorder.ToolSettings {
        typealias J = ActionRecorder.JSONValue
        func trimmed(_ value: Double) -> String {
            var text = String(format: "%.3f", value)
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            return text
        }
        func inputName(_ input: BrushInput) -> String {
            switch input {
            case .pressure: return "pressure"
            case .tiltAngle: return "tiltAngle"
            case .tiltDirection: return "tiltDirection"
            case .direction: return "direction"
            case .taper: return "taper"
            case .velocity: return "velocity"
            case .random: return "random"
            }
        }
        var fields: [(String, J)] = [("tool", .str(selectedTool.rawValue)),
                                     ("color", .str(brushColor.hexString))]
        if let stroke = selectedTool.strokeTool {
            let profile = toolProfiles[stroke]
            let brush = profile.preset
            fields += [("brush", .str(brush.name)),
                       ("size", .str("\(trimmed(sizePercent(of: stroke) * 100))% = \(trimmed(Double(profile.size))) px")),
                       ("opacity", .str("\(trimmed(profile.opacity * 100))%")),
                       ("pressure", .str(brush.modulations.rows.isEmpty ? "none"
                            : brush.modulations.rows.map { "\($0.output.rawValue)<-\(inputName($0.input))x\(trimmed($0.amount))" }
                                .joined(separator: ","))),
                       ("spacing", .str(trimmed(brush.dab.spacing))),
                       ("stabilization", .str(trimmed(brush.stroke.stabilization)))]
        } else if selectedTool == .fill {
            let settings = fillSettings
            let references = layers.filter(\.isFillReference).map(\.name)
            fields += [("fillType", .str(fillMode.rawValue)),
                       ("mendGaps", .bool(settings.mendsGaps)),
                       ("mendReach", .str(trimmed(Double(settings.mendReach)))),
                       ("edgeOverlap", .str(trimmed(Double(fillEdgeOverlap)))),
                       ("gapClosing", .str(trimmed(Double(settings.gapClosing)))),
                       ("threshold", .str(trimmed(Double(settings.threshold)))),
                       ("canvasEdgeIsBoundary", .bool(settings.canvasEdgeIsBoundary)),
                       ("references", .str("\(references.count) of \(layers.count): \(references.joined(separator: "|"))"))]
        }
        if layers.indices.contains(currentLayerIndex) {
            let layer = layers[currentLayerIndex]
            fields += [("targetLayer", .str("\(currentLayerIndex) \(layer.name) (\(layer.kind))"))]
        }
        return fields
    }
}
