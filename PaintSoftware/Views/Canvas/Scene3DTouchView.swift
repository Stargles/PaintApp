import UIKit

/// **`CanvasTouchOwner.scene3DView` on the glass** (FIGURE_3D.md §5.6): pinned to the canvas container and
/// interactive exactly while `CanvasTouchInputs.scene3DViewIsCapturing`. One finger (or the Pencil, which acts as a
/// finger here): a tap picks — `onTap` with the canvas point (this view is pinned to the container, whose bounds
/// are the canvas) — and a drag past the slop orbits, `onOrbit` with the travel in screen points (window
/// coordinates, which neither zoom nor a turned canvas moves) since the last report. A second finger ends the orbit; the pair is
/// `CanvasTouchCore`'s, which sends it to the free view (`CanvasTouchCore.NavigationTarget.scene3DView`).
///
/// Plain touches rather than a recognizer: no recognizer of an overlay's own is ever `.began`, so the two-finger
/// navigation's `mayNavigate` never sees a drag holding a touch here, and a second finger always pans.
final class Scene3DTouchView: UIView {
    var onTap: ((CGPoint) -> Void)?
    var onOrbitBegan: (() -> Void)?
    var onOrbit: ((CGVector) -> Void)?
    var onOrbitEnded: (() -> Void)?

    /// A press that travels less than this, in screen points, is a tap.
    static let slop: CGFloat = 10

    private var tracked: UITouch?
    private var start: CGPoint = .zero
    private var last: CGPoint = .zero
    private var orbiting = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        accessibilityIdentifier = "canvas.scene3DTouch"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let all = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? touches
        guard tracked == nil, all.count == 1, let touch = touches.first else {
            finish()
            return
        }
        tracked = touch
        start = touch.location(in: nil)
        last = start
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked, touches.contains(tracked) else { return }
        let live = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 1
        guard live == 1 else {
            finish()
            return
        }
        let now = tracked.location(in: nil)
        if !orbiting {
            guard hypot(now.x - start.x, now.y - start.y) >= Self.slop else { return }
            orbiting = true
            onOrbitBegan?()
        }
        onOrbit?(CGVector(dx: now.x - last.x, dy: now.y - last.y))
        last = now
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked, touches.contains(tracked) else { return }
        if !orbiting { onTap?(tracked.location(in: self)) }
        finish()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked, touches.contains(tracked) else { return }
        finish()
    }

    /// The finger lifted, a second one joined, or the system took the touch: an orbit ends where it is.
    private func finish() {
        if orbiting { onOrbitEnded?() }
        orbiting = false
        tracked = nil
    }
}
