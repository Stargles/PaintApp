import UIKit

/// **`CanvasTouchOwner.scene3DView` and `.scene3DHandle` on the glass** (FIGURE_3D.md §5.3, §5.6, §5.8): pinned to the
/// canvas container and interactive exactly while `CanvasTouchInputs.scene3DViewIsCapturing`. One finger (or the
/// Pencil, which acts as a finger here; owner Q5): a press that lands on a handle — a joint dot (Pose), the gizmo's
/// arrows, rings and centre (Move and Rotate) or a tapped joint's rings — takes it (`grabAt`): a tap
/// (`onGrabTapped`), a drag past the slop (`onGrabBegan`, `onGrabMoved` with the canvas point, `onGrabEnded`);
/// anywhere else a tap picks — `onTap` with the canvas point (this view is pinned to
/// the container, whose bounds are the canvas) — and a drag orbits, `onOrbit` with the travel in screen points
/// (window coordinates, which neither zoom nor a turned canvas moves) since the last report. A second finger ends
/// either; the pair is `CanvasTouchCore`'s, which sends it to the free view
/// (`CanvasTouchCore.NavigationTarget.scene3DView`).
///
/// It also draws the dots and the handles (`showChrome`): canvas chrome, never rendered into the layer, a fixed size
/// on screen.
///
/// Plain touches rather than a recognizer: no recognizer of an overlay's own is ever `.began`, so the two-finger
/// navigation's `mayNavigate` never sees a drag holding a touch here, and a second finger always pans.
final class Scene3DTouchView: UIView {
    var onTap: ((CGPoint) -> Void)?
    var onOrbitBegan: (() -> Void)?
    var onOrbit: ((CGVector) -> Void)?
    var onOrbitEnded: (() -> Void)?
    /// What a press at a canvas point takes, given canvas points to a screen point (`CanvasManager.scene3DGrab`).
    var grabAt: ((CGPoint, CGFloat) -> Scene3DGrab?)?
    var onGrabTapped: ((Scene3DGrab) -> Void)?
    var onGrabBegan: ((Scene3DGrab, CGPoint) -> Void)?
    var onGrabMoved: ((CGPoint) -> Void)?
    var onGrabEnded: (() -> Void)?

    /// A press that travels less than this, in screen points, is a tap.
    static let slop: CGFloat = 10

    private var tracked: UITouch?
    private var start: CGPoint = .zero
    private var last: CGPoint = .zero
    private var orbiting = false
    /// What the press landed on, and whether its drag has begun.
    private var grab: Scene3DGrab?
    private var posing = false
    private let dotsLayer = CAShapeLayer(), ringsLayer = CAShapeLayer(), selectedLayer = CAShapeLayer()
    /// The handles in red, green and blue (X / Bend, Y / Twist, Z / Side; Blender's colours), and the centre.
    private let handleLayers = [UIColor.systemRed, .systemGreen, .systemBlue].map { colour -> CAShapeLayer in
        let layer = CAShapeLayer()
        layer.fillColor = nil
        layer.strokeColor = colour.cgColor
        layer.lineCap = .round
        layer.lineJoin = .round
        return layer
    }
    private let centreLayer = CAShapeLayer()
    private(set) var shown: (dots: [Scene3DJointDot], selected: String?, pinned: Set<String>,
                             handles: Scene3DGizmo.Basis?) = ([], nil, [], nil)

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
        centreLayer.fillColor = UIColor.white.withAlphaComponent(0.35).cgColor
        centreLayer.strokeColor = UIColor.white.cgColor
        for sub in handleLayers + [centreLayer, dotsLayer, selectedLayer, ringsLayer] { layer.addSublayer(sub) }
    }

    /// One screen point in this view's (canvas) points: the dots keep their size on screen at any zoom.
    var canvasPerScreenPoint: CGFloat {
        guard window != nil else { return 1 }
        let unit = convert(CGRect(x: 0, y: 0, width: 1, height: 0), from: nil)
        return max(abs(unit.width), 0.001)
    }

    /// Whether a touch at `point` (this view's points) lands on a handle — the chrome question (`CanvasTouchChrome`).
    func claimsTouch(at point: CGPoint) -> Bool {
        isUserInteractionEnabled && grabAt?(point, canvasPerScreenPoint) != nil
    }

    /// **Draws the selected figure's dots and handles** (§5.3, §5.8): blue dots; the selected joint's larger and
    /// orange; a pinned hand or foot a hollow orange ring, as Puppet's pins look; the gizmo's arrows (with heads) and
    /// rings, or a joint's rings, in their axes' colours, and the centre a white disc. `canvas.host`'s `s3dots:` and
    /// `s3giz:` fields say where each is on screen (the host hides its descendants from XCUITest).
    func showChrome(dots: [Scene3DJointDot], selected: String?, pinned: Set<String>, handles: Scene3DGizmo.Basis?) {
        shown = (dots, selected, pinned, handles)
        let unit = canvasPerScreenPoint
        let strokes = handleLayers.map { _ in CGMutablePath() }, centre = CGMutablePath()
        for (handle, points) in handles.map({ Scene3DGizmo.shapes($0, unit: unit) }) ?? [] {
            guard let colour = handle.colour else {
                let r = Scene3DGizmo.centreRadius * unit
                centre.addEllipse(in: CGRect(x: points[0].x - r, y: points[0].y - r, width: 2 * r, height: 2 * r))
                continue
            }
            strokes[colour].addLines(between: points)
            if handle.isArrow, let tip = points.last, let from = points.first {
                // The head: two barbs back from the tip.
                let length = max(hypot(tip.x - from.x, tip.y - from.y), 0.001)
                let (ux, uy) = ((tip.x - from.x) / length, (tip.y - from.y) / length)
                let (back, wide) = (11 * unit, 6 * unit)
                let left = CGPoint(x: tip.x - ux * back - uy * wide, y: tip.y - uy * back + ux * wide)
                let right = CGPoint(x: tip.x - ux * back + uy * wide, y: tip.y - uy * back - ux * wide)
                strokes[colour].addLines(between: [left, tip, right])
            }
        }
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
        for (sub, path) in Array(zip(handleLayers, strokes)) + [(centreLayer, centre)] {
            sub.frame = bounds
            sub.path = path
            sub.lineWidth = (sub === centreLayer ? 1.5 : 3) * unit
        }
        CATransaction.commit()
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
        grab = grabAt?(touch.location(in: self), canvasPerScreenPoint)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked, touches.contains(tracked) else { return }
        let live = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 1
        guard live == 1 else {
            finish()
            return
        }
        let now = tracked.location(in: nil)
        if let grab {
            if !posing {
                guard hypot(now.x - start.x, now.y - start.y) >= Self.slop else { return }
                posing = true
                onGrabBegan?(grab, convert(start, from: nil))
            }
            onGrabMoved?(tracked.location(in: self))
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
        if let grab, !posing {
            onGrabTapped?(grab)
        } else if grab == nil, !orbiting {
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
        if posing { onGrabEnded?() }
        orbiting = false
        posing = false
        grab = nil
        tracked = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        showChrome(dots: shown.dots, selected: shown.selected, pinned: shown.pinned, handles: shown.handles)
    }
}
