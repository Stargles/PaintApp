import UIKit

/// **`CanvasTouchOwner.scene3DView` and `.scene3DJointDot` on the glass** (FIGURE_3D.md §5.3, §5.6): pinned to the
/// canvas container and interactive exactly while `CanvasTouchInputs.scene3DViewIsCapturing`. One finger (or the
/// Pencil, which acts as a finger here; owner Q5): a press that lands on a joint dot of the selected figure poses —
/// a tap selects the joint (`onDotTapped`), a drag past the slop moves it (`onPoseBegan`, `onPoseMoved` with the
/// canvas point, `onPoseEnded`); anywhere else a tap picks — `onTap` with the canvas point (this view is pinned to
/// the container, whose bounds are the canvas) — and a drag orbits, `onOrbit` with the travel in screen points
/// (window coordinates, which neither zoom nor a turned canvas moves) since the last report. A second finger ends
/// either; the pair is `CanvasTouchCore`'s, which sends it to the free view
/// (`CanvasTouchCore.NavigationTarget.scene3DView`).
///
/// It also draws the dots (`showDots`): canvas chrome, never rendered into the layer, a fixed size on screen.
///
/// Plain touches rather than a recognizer: no recognizer of an overlay's own is ever `.began`, so the two-finger
/// navigation's `mayNavigate` never sees a drag holding a touch here, and a second finger always pans.
final class Scene3DTouchView: UIView {
    var onTap: ((CGPoint) -> Void)?
    var onOrbitBegan: (() -> Void)?
    var onOrbit: ((CGVector) -> Void)?
    var onOrbitEnded: (() -> Void)?
    /// The joint whose dot is within reach of a canvas point, given the reach in canvas points.
    var dotAt: ((CGPoint, CGFloat) -> String?)?
    var onDotTapped: ((String) -> Void)?
    var onPoseBegan: ((String, CGPoint) -> Void)?
    var onPoseMoved: ((CGPoint) -> Void)?
    var onPoseEnded: (() -> Void)?

    /// A press that travels less than this, in screen points, is a tap.
    static let slop: CGFloat = 10

    private var tracked: UITouch?
    private var start: CGPoint = .zero
    private var last: CGPoint = .zero
    private var orbiting = false
    /// The dot the press landed on, and whether its drag has begun.
    private var dot: String?
    private var posing = false
    private let dotsLayer = CAShapeLayer(), ringsLayer = CAShapeLayer(), selectedLayer = CAShapeLayer()
    private var shown: (dots: [Scene3DJointDot], selected: String?, pinned: Set<String>) = ([], nil, [])

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        accessibilityIdentifier = "canvas.scene3DTouch"
        dotsLayer.fillColor = UIColor.systemBlue.cgColor
        dotsLayer.strokeColor = UIColor.white.cgColor
        ringsLayer.fillColor = nil
        ringsLayer.strokeColor = UIColor.systemOrange.cgColor
        selectedLayer.fillColor = UIColor.systemOrange.cgColor
        selectedLayer.strokeColor = UIColor.white.cgColor
        for sub in [dotsLayer, selectedLayer, ringsLayer] { layer.addSublayer(sub) }
    }

    /// One screen point in this view's (canvas) points: the dots keep their size on screen at any zoom.
    private var canvasPerScreenPoint: CGFloat {
        guard window != nil else { return 1 }
        let unit = convert(CGRect(x: 0, y: 0, width: 1, height: 0), from: nil)
        return max(abs(unit.width), 0.001)
    }

    /// Whether a touch at `point` (this view's points) lands on a dot — the chrome question (`CanvasTouchChrome`).
    func claimsTouch(at point: CGPoint) -> Bool {
        isUserInteractionEnabled && dotAt?(point, CanvasManager.scene3DDotReach * canvasPerScreenPoint) != nil
    }

    /// **Draws the selected figure's dots** (§5.3): blue dots; the selected joint's larger and orange; a pinned hand
    /// or foot a hollow orange ring, as Puppet's pins look. Each dot is an accessibility element named
    /// `scene3D.dot.<joint>` at its place.
    func showDots(_ dots: [Scene3DJointDot], selected: String?, pinned: Set<String>) {
        shown = (dots, selected, pinned)
        let unit = canvasPerScreenPoint
        let dot = CGMutablePath(), ring = CGMutablePath(), chosen = CGMutablePath()
        for d in dots {
            if pinned.contains(d.joint) {
                let r = 9 * unit
                ring.addEllipse(in: CGRect(x: d.point.x - r, y: d.point.y - r, width: 2 * r, height: 2 * r))
            } else {
                let r = (d.joint == selected ? 7 : 5) * unit
                (d.joint == selected ? chosen : dot)
                    .addEllipse(in: CGRect(x: d.point.x - r, y: d.point.y - r, width: 2 * r, height: 2 * r))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (sub, path) in [(dotsLayer, dot), (ringsLayer, ring), (selectedLayer, chosen)] {
            sub.frame = bounds
            sub.path = path
            sub.lineWidth = (sub === ringsLayer ? 3 : 1.5) * unit
        }
        CATransaction.commit()
        accessibilityElements = dots.map { d in
            let element = UIAccessibilityElement(accessibilityContainer: self)
            element.accessibilityIdentifier = "scene3D.dot.\(d.joint)"
            element.accessibilityLabel = d.joint
            element.accessibilityFrameInContainerSpace = CGRect(x: d.point.x - 11 * unit, y: d.point.y - 11 * unit,
                                                                width: 22 * unit, height: 22 * unit)
            return element
        }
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
        dot = dotAt?(touch.location(in: self), CanvasManager.scene3DDotReach * canvasPerScreenPoint)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked, touches.contains(tracked) else { return }
        let live = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 1
        guard live == 1 else {
            finish()
            return
        }
        let now = tracked.location(in: nil)
        if let dot {
            if !posing {
                guard hypot(now.x - start.x, now.y - start.y) >= Self.slop else { return }
                posing = true
                onPoseBegan?(dot, convert(start, from: nil))
            }
            onPoseMoved?(tracked.location(in: self))
            return
        }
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
        if let dot, !posing {
            onDotTapped?(dot)
        } else if dot == nil, !orbiting {
            onTap?(tracked.location(in: self))
        }
        finish()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked, touches.contains(tracked) else { return }
        finish()
    }

    /// The finger lifted, a second one joined, or the system took the touch: an orbit or a pose ends where it is.
    private func finish() {
        if orbiting { onOrbitEnded?() }
        if posing { onPoseEnded?() }
        orbiting = false
        posing = false
        dot = nil
        tracked = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        showDots(shown.dots, selected: shown.selected, pinned: shown.pinned)
    }
}
