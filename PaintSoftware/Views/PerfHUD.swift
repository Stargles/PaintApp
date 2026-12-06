import SwiftUI
import Combine
import QuartzCore
import Metal

/// Tracks instantaneous frame rate via `CADisplayLink`. Deliberately does nothing at all while
/// stopped (the HUD's default state) — `start()`/`stop()` add/remove the display link itself, so
/// there's no per-frame work (and therefore no way this counter could itself be "the reason it's
/// slow") when the HUD is hidden. See `PerfHUD` below, which starts and stops it.
final class PerfMonitor: ObservableObject {
    @Published private(set) var fps: Double = 0
    @Published private(set) var frameTimeMS: Double = 0

    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    // Exponential moving average so the HUD reads as a stable number instead of visibly jittering
    // every single frame (raw per-frame deltas are noisy even when drawing is perfectly smooth).
    private var smoothedFPS: Double?

    var isRunning: Bool { displayLink != nil }

    func start() {
        guard displayLink == nil else { return }
        lastTimestamp = nil
        smoothedFPS = nil
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
        smoothedFPS = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        defer { lastTimestamp = link.timestamp }
        guard let last = lastTimestamp else { return }
        let delta = link.timestamp - last
        guard delta > 0 else { return }
        let instantaneous = 1.0 / delta
        let smoothed = smoothedFPS.map { $0 * 0.9 + instantaneous * 0.1 } ?? instantaneous
        smoothedFPS = smoothed
        fps = smoothed
        frameTimeMS = delta * 1000
    }
}

/// **The HUD's state: whether it is showing, and the monitor that runs only while it is.** Held by
/// `DrawingView`, which hands it to the two places the HUD appears — the toggle at the head of the side
/// rail and the readout over the canvas — so neither owns the other's lifetime. On editor teardown
/// this owner stops the monitor before releasing it; the display link retains its target, so the
/// monitor cannot be responsible for breaking that cycle from `deinit`.
///
/// Default OFF; while hidden `PerfMonitor` and `PerfSampler` are fully stopped (no `CADisplayLink`, no
/// timer, no per-frame work whatsoever) — see their `start`/`stop`. So "don't make it slow and
/// intensive" can actually be checked while drawing instead of just assumed.
final class PerfHUD: ObservableObject {
    @Published var isVisible = false {
        didSet {
            guard isVisible != oldValue else { return }
            if isVisible { monitor.start(); sampler.start() } else { monitor.stop(); sampler.stop() }
        }
    }
    let monitor = PerfMonitor()
    let sampler = PerfSampler()

    deinit { monitor.stop(); sampler.stop() }
}

/// What the profiler reads off the baker, which is main's to hand over: the bar's inputs (value copies,
/// no walk), the frame count and whether the loop is working.
nonisolated struct PerfBakeInput {
    var bar: FrameBaker.BarInputs
    var frames: Int
    var state: String
}

/// **One reading of the app's own health**, every figure from a surface that already exists: the
/// process's footprint against its limit and the GPU's allocation, the memory budget's holdings and
/// refusals, the scheduler's late R1 answers, the bake bar's unbaked frames and the frame store's bytes
/// on disk, and the thermal state. Left out for want of a cheap source: R1 work pending (the scheduler
/// keeps no count outside its lock) and the baker's per-step name (a string census line).
nonisolated struct PerfSample: Equatable {
    var footprint = 0
    var limit = 0
    var gpu = 0
    var budgetHeld = 0
    var budgetTotal = 0
    var refusals = 0
    var lateAnswers = 0
    /// `name waited+ran ms` of the last R1 answer, if any has landed.
    var lastAnswer: String?
    var unbakedFrames = 0
    var frames = 0
    var bakerState = "no baker"
    var storeBytes = 0
    var thermal = ProcessInfo.ThermalState.nominal

    private static let device = MTLCreateSystemDefaultDevice()

    /// Reads every figure. Off main: the budget and scheduler take their locks, the bar's walk is one
    /// store lookup per frame.
    static func read(_ bake: PerfBakeInput?) -> PerfSample {
        var sample = PerfSample()
        sample.footprint = MemoryBudget.residentFootprintBytes()
        sample.limit = MemoryBudget.appLimitBytes
        sample.gpu = Int(device?.currentAllocatedSize ?? 0)
        let budget = MemoryBudget.shared
        sample.budgetHeld = budget.heldBytes
        sample.budgetTotal = budget.totalBytes
        sample.refusals = budget.refusals
        let stats = Scheduler.shared.stats
        sample.lateAnswers = stats.lateAnswers
        sample.lastAnswer = stats.lastAnswer.map { "\($0.name) \($0.waitedMs)+\($0.ranMs) ms" }
        if let bake {
            sample.frames = bake.frames
            sample.unbakedFrames = (0..<max(0, bake.frames)).count { bake.bar.unbakedReason(atFrame: $0) != nil }
            sample.bakerState = bake.state
            sample.storeBytes = bake.bar.store.totalBytes
        }
        sample.thermal = ProcessInfo.processInfo.thermalState
        return sample
    }

    /// The readout, a line each: memory, budget, scheduler, bake, disk and heat.
    var lines: [String] {
        func mb(_ bytes: Int) -> Int { bytes >> 20 }
        let heat: String = switch thermal {
        case .nominal: "cool"; case .fair: "fair"; case .serious: "serious"; case .critical: "critical"
        @unknown default: "unknown"
        }
        return [
            "mem \(mb(footprint)) / \(mb(limit)) MB, gpu \(mb(gpu))",
            "budget \(mb(budgetHeld)) / \(mb(budgetTotal)) MB, refused \(refusals)",
            "R1 late \(lateAnswers)" + (lastAnswer.map { ", last " + $0 } ?? ""),
            "bake \(bakerState), \(unbakedFrames) / \(frames) frames unbaked",
            "disk \(mb(storeBytes)) MB, heat \(heat)",
        ]
    }
}

/// **The profiler's clock: a 2 Hz timer that exists only between `start()` and `stop()`**, never the
/// display link. Each tick takes the baker's inputs on main (`bakeInput`, value copies), reads every
/// figure on a utility queue and publishes the result back on main; a reading that lands after `stop()`
/// is dropped. The timer holds the sampler weakly, so releasing the HUD frees it.
final class PerfSampler: ObservableObject {
    @Published private(set) var sample: PerfSample?
    /// Set by whoever can see a baker; read on main at each tick.
    var bakeInput: () -> PerfBakeInput? = { nil }

    private let interval: TimeInterval
    private let read: @Sendable (PerfBakeInput?) -> PerfSample
    private let queue = DispatchQueue(label: "PerfSampler", qos: .utility)
    private var timer: DispatchSourceTimer?
    /// Bumped by `stop()`, so a reading in flight cannot publish into the next run.
    private var run = 0

    var isRunning: Bool { timer != nil }

    init(interval: TimeInterval = 0.5, read: @escaping @Sendable (PerfBakeInput?) -> PerfSample = PerfSample.read) {
        self.interval = interval
        self.read = read
    }

    func start() {
        guard timer == nil else { return }
        let mine = run
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.tick(run: mine) }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        run += 1
        sample = nil
    }

    private func tick(run mine: Int) {
        let input = bakeInput()
        let read = read
        queue.async {
            let reading = read(input)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.run == mine, self.timer != nil else { return }
                self.sample = reading
            }
        }
    }
}

/// The HUD's switch. **It lives in the side rail's empty head, not over the canvas**: it used to be
/// an overlay on the canvas area's top-leading corner, which is exactly where every leading dropdown
/// (Actions, Select, …) opens — so it sat on the dropdown's title corner and covered the "A" of
/// "Actions" at every window size. A control that is a child of the rail has no coordinates in common
/// with a panel that opens over the canvas.
struct PerfHUDToggle: View {
    @ObservedObject var hud: PerfHUD

    var body: some View {
        Button(action: { hud.isVisible.toggle() }) {
            Image(systemName: "speedometer")
                .font(.footnote)
                .foregroundColor(hud.isVisible ? .green : .white.opacity(0.5))
                .frame(width: 26, height: 26)
                .background(Color.black.opacity(0.5))
                .clipShape(Circle())
        }
        .accessibilityIdentifier("perfHUD.toggle")
        .accessibilityLabel(hud.isVisible ? "Performance HUD: on" : "Performance HUD: off")
    }
}

/// The HUD's numbers, tucked below the top toolbar on the leading side. Drawn **under** the dropdowns
/// (`DrawingView` orders it) and never taking a touch, so a panel that opens here covers it rather
/// than the reverse, and the switch that turns it off is never beneath anything.
struct PerfHUDReadout: View {
    @ObservedObject var hud: PerfHUD
    @ObservedObject var canvasManager: CanvasManager

    var body: some View {
        if hud.isVisible {
            PerfHUDStats(monitor: hud.monitor, sampler: hud.sampler, canvasManager: canvasManager)
                .onAppear {
                    hud.sampler.bakeInput = { [weak canvasManager] in
                        guard let baker = canvasManager?.madeFrameBaker, let canvasManager else { return nil }
                        let state = baker.isClosed ? "closed" : baker.isSuspended ? "suspended" : baker.isBaking ? "baking" : "idle"
                        return PerfBakeInput(bar: baker.barInputs, frames: canvasManager.contentEndFrame, state: state)
                    }
                }
        }
    }
}

private struct PerfHUDStats: View {
    @ObservedObject var monitor: PerfMonitor
    @ObservedObject var sampler: PerfSampler
    @ObservedObject var canvasManager: CanvasManager

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%.0f fps", monitor.fps))
                    .font(.system(.caption, design: .monospaced).bold())
                Text(String(format: "%.1f ms/frame", monitor.frameTimeMS))
                    .font(.system(.caption2, design: .monospaced))
                Text("\(canvasManager.layers.count) layers, \(totalCelCount) cels")
                    .font(.system(.caption2, design: .monospaced))
            }
            .accessibilityIdentifier("perfHUD.stats")
            .accessibilityValue(String(format: "%.0f", monitor.fps))
            if let sample = sampler.sample {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(sample.lines, id: \.self) { Text($0) }
                }
                .font(.system(.caption2, design: .monospaced))
                .accessibilityIdentifier("perfHUD.profile")
            }
        }
        .foregroundColor(.white)
        .padding(8)
        // **Near-opaque with a hairline, so one box holds every line on any ground**: translucent black
        // vanished over the canvas's black margin and showed grey over white paper, leaving the lines
        // half on black and half on a grey box.
        .background(Color(white: 0.08).opacity(0.94), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.3), lineWidth: 1))
        .fixedSize()
    }

    private var totalCelCount: Int {
        canvasManager.layers.reduce(0) { $0 + $1.cels.count }
    }
}
