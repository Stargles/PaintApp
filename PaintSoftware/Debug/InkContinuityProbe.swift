import UIKit

/// **Whether a stroke ever leaves the screen on its way into the layer's picture** — SCHEDULER.md
/// rule 10 read off the committed layer tree rather than off a screenshot.
///
/// A screenshot is one frame in several, taken hundreds of milliseconds apart, and the owner's flicker
/// is one frame or two (TODO item 7). So this samples **every main-thread turn**: a run-loop observer
/// ordered after Core Animation's own commit observer reads a few pixels of the window's layer tree,
/// which is the state that commit just handed the render server.
///
/// The pixel is the middle of the stroke's own path, read just before the lift is processed — what the
/// pen laid down and the screen was showing. From the lift to `settleSeconds` after it, a sample that
/// has lost that ink, or shows it twice, is a committed state with the stroke wrong: a dip. (A stroke
/// whose middle was bare paper at the lift says nothing and is not counted.)
///
/// Armed by `-uiTestInkProbe` on the simulator only, and published on `canvas.host` as
/// `ink:<strokes watched>,<dips>` plus the series of the first dip (`ms:stroke grey/paper grey`).
@MainActor
enum InkContinuityProbe {

    /// How long after the lift a stroke is still watched: past the longest pen-up render the staged
    /// tests ask for (`-uiTestSlowVectorRenderMillis`) and the bake that follows it.
    static let settleSeconds: CFTimeInterval = 3

    /// How far the stroke's grey may move between the lift and the end: a dip is ink gone, a rise is
    /// ink drawn twice — a translucent stroke shows both.
    static let tolerance = 24

    static let isOn = ProjectBackupManager.isSimulator
        && ProcessInfo.processInfo.arguments.contains("-uiTestInkProbe")

    /// Told when a watched stroke is settled, so the published field is current without another pass.
    static var onChange: (() -> Void)?

    private struct Run {
        var path: [CGPoint] = []
        weak var window: UIWindow?
        var point: CGPoint?
        /// What the middle of the stroke read at the lift.
        var baseline = 0
        /// A point of bare paper well clear of the stroke, white at the lift: it must stay white.
        var paper: CGPoint?
        var lifted: CFTimeInterval = 0
        var dipped = false
        /// Each sample: ms after the lift, the stroke's grey, and the bare-paper point's grey (nil once
        /// it is no longer watched) — a dip on either is in the published series.
        var series: [(ms: Int, gray: Int, paper: Int?)] = []
    }

    /// The stroke under the pen, until its lift.
    private static var drawing: Run?
    /// **Every lifted stroke still inside its settle time** — a quick next stroke does not end the
    /// watch on the one before: the owner lays strokes down one after another, and the picture that
    /// lands for the first one lands while the next is under the pen.
    private static var lifted: [Run] = []
    private static var observer: CFRunLoopObserver?
    private static var watched = 0
    private static var dips = 0
    private static var firstDip = ""

    /// A stroke's first touch, in `window`'s coordinates. **Brush strokes only** (`StrokeCanvasView` asks): an
    /// eraser's path is meant to take the ink it crosses, so watching its middle — on the ink it cut whenever the
    /// touches crowd there — counted the cut itself as a dip (Dec 9: `StrokeUndoSceneUITests`' eraser test red in
    /// Release exactly when the eraser's stroke was watched, never otherwise).
    static func strokeBegan(at point: CGPoint, in window: UIWindow?) {
        guard isOn, let window else { return }
        // A new stroke may be drawn across another's bare-paper point; from here only its ink is watched.
        for index in lifted.indices { lifted[index].paper = nil }
        drawing = Run(path: [point], window: window)
    }

    static func strokeMoved(to point: CGPoint) {
        guard isOn else { return }
        drawing?.path.append(point)
    }

    /// The lift, before anything is done about it: what the screen shows now is the stroke.
    static func strokeLifting() {
        guard isOn, var current = drawing, let window = current.window else { return }
        drawing = nil
        let point = current.path[current.path.count / 2]
        let baseline = pixel(at: point, in: window)
        guard baseline < 200 else { return }
        current.baseline = baseline
        current.point = point
        let clear = CGPoint(x: point.x, y: point.y + 140)
        if pixel(at: clear, in: window) > 240 { current.paper = clear }
        current.lifted = CACurrentMediaTime()
        lifted.append(current)
        watched += 1
        // Idle after the settle there is no turn to end the run, so one is made.
        DispatchQueue.main.asyncAfter(deadline: .now() + settleSeconds + 0.1) { settleDue() }
        guard observer == nil else { return }
        // After Core Animation's commit observer (order 2,000,000), so what is read is what was committed.
        let created = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_100_000) { _, _ in
            MainActor.assumeIsolated { sample() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), created, .commonModes)
        observer = created
    }

    /// The `ink:` field.
    static var field: String {
        "\(watched),\(dips)" + (firstDip.isEmpty ? "" : " inkdip:\(firstDip)")
    }

    private static func sample() {
        guard !lifted.isEmpty else { return }
        let now = CACurrentMediaTime()
        for index in lifted.indices {
            guard let point = lifted[index].point, let window = lifted[index].window else { continue }
            let gray = pixel(at: point, in: window)
            let paper = lifted[index].paper.map { pixel(at: $0, in: window) }
            lifted[index].series.append((Int((now - lifted[index].lifted) * 1000), gray, paper))
            if abs(gray - lifted[index].baseline) > Self.tolerance { lifted[index].dipped = true }
            if let paper, paper < 200 { lifted[index].dipped = true }
        }
        settleDue()
    }

    /// Ends the watch on every stroke past its settle time.
    private static func settleDue() {
        let now = CACurrentMediaTime()
        let due = lifted.filter { now - $0.lifted > settleSeconds }
        guard !due.isEmpty else { return }
        lifted.removeAll { now - $0.lifted > settleSeconds }
        for run in due where run.dipped {
            dips += 1
            if firstDip.isEmpty {
                firstDip = run.series.map { "\($0.ms):\($0.gray)" + ($0.paper.map { "/\($0)" } ?? "") }
                    .joined(separator: ",")
            }
        }
        DispatchQueue.main.async { onChange?() }
    }

    /// The window's layer tree, drawn at `point`: a grey value, white where nothing is drawn — the
    /// mean of a 3×3 patch, so one texture pixel of a rough edge is not a verdict.
    private static func pixel(at point: CGPoint, in window: UIWindow) -> Int {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 3, height: 3), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3, height: 3))
            context.cgContext.translateBy(x: 1.5 - point.x, y: 1.5 - point.y)
            window.layer.render(in: context.cgContext)
        }
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 255 }
        let bpp = cg.bitsPerPixel / 8
        var sum = 0
        for y in 0..<3 { for x in 0..<3 {
            let o = y * cg.bytesPerRow + x * bpp
            sum += Int(bytes[o]) + Int(bytes[o + 1]) + Int(bytes[o + 2])
        } }
        return sum / 27
    }
}
