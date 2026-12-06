import UIKit

/// **Puppet's pins on the canvas** (TODO 12, PUPPET_WARP.md §5) — the overlay the Move box gives way to
/// while Puppet is the mode.
///
/// The owner's gestures, all on this one view (Nov 27, and the Dec 4 answers to Q2):
/// - a **tap** inside the piece drops a pin; a tap on a pin removes it;
/// - a **drag** from a pin moves it and the piece bends around it while the others stay put; a drag from
///   anywhere else inside the piece drops a pin there and bends with it in the same drag (Q2).
///
/// It claims a touch on a pin or inside the piece and nothing else (`claimsTouch(at:)`), so a touch
/// outside the piece is still the Move's tap-away commit (LASSO_MOVE.md §5.12) and two fingers still pan.
/// Pins are `CALayer`s placed in canvas points, like the box's grips: a drag moves its pin's layer on the
/// touch itself and tells the model, which hands the lane the newest target — no SwiftUI pass, no render
/// on main (SCHEDULER.md rules 1–2).
final class PuppetOverlayView: CanvasPlaneView {

    // MARK: - Callbacks

    /// A touch landed on a pin or inside the piece — the Move-box touch rule, then the pin action's start.
    var onTouchDown: (() -> Void)?
    /// That touch lifted or was cancelled — the pin action's end.
    var onTouchUp: (() -> Void)?
    /// Drop a pin at a canvas point; the model answers its id, or nil when it refused.
    var onDrop: ((CGPoint) -> PuppetRig.PinID?)?
    var onDrag: ((PuppetRig.PinID, CGPoint) -> Void)?
    var onRemove: ((PuppetRig.PinID) -> Void)?

    // MARK: - Chrome, in screen points

    /// 20 pt across with a clear middle 12 pt across — wider than the 16-pt dot it replaced, so a line
    /// of ordinary width shows whole inside it.
    private static let pinScreenDiameter: CGFloat = 20
    /// The ring's width: a pink band over a white one a point wider each side, so the ring reads on dark
    /// ink and on white paper alike.
    private static let pinScreenRingWidth: CGFloat = 2.5
    private static let pinScreenHaloWidth: CGFloat = 4
    /// How far from a pin a finger still grabs it — the box grips' reach.
    private static let pinScreenReach: CGFloat = 22
    /// How far a touch travels before it is a drag rather than a tap.
    private static let dragScreenSlop: CGFloat = 6

    var canvasScale: CGFloat = 1 {
        didSet {
            guard canvasScale != oldValue, canvasScale > 0 else { return }
            layoutPins()
        }
    }

    private var safeScale: CGFloat { max(canvasScale, 0.01) }
    private var pinReach: CGFloat { Self.pinScreenReach / safeScale }

    // MARK: - State

    private(set) var isActive = false
    /// The piece the pins act on, as a closed outline in canvas points (the Move box as drawn).
    private var piece: CGPath?
    /// The pins as last drawn, in canvas points.
    private(set) var pins: [PuppetPin] = []
    private var pinLayers: [PuppetRig.PinID: CALayer] = [:]

    /// The touch in progress: where it went down, the pin under it if any, and the pin it is dragging
    /// once it has travelled past the slop.
    private struct Touch {
        let touch: UITouch
        let start: CGPoint
        let grabbed: PuppetRig.PinID?
        var dragging: PuppetRig.PinID?
        var travelled = false
    }
    private var touch: Touch?
    var isDragging: Bool { touch?.dragging != nil }

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isHidden = true
        isUserInteractionEnabled = false
        isMultipleTouchEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Driving it

    /// Shows the pins over `pieceCorners` (canvas points), or takes the overlay down when not `isActive`.
    /// The pin being dragged keeps the place the finger gave it: the model's copy is the same point.
    func update(isActive: Bool, pieceCorners: [CGPoint], pins: [PuppetPin], canvasScale: CGFloat) {
        self.canvasScale = canvasScale
        guard isActive, pieceCorners.count >= 3 else {
            deactivate()
            return
        }
        if !self.isActive {
            self.isActive = true
            isHidden = false
            isUserInteractionEnabled = true
        }
        let outline = CGMutablePath()
        outline.addLines(between: pieceCorners)
        outline.closeSubpath()
        piece = outline
        guard pins != self.pins || pinLayers.count != pins.count else { return }
        self.pins = pins
        layoutPins()
    }

    func deactivate() {
        guard isActive else { return }
        endTouch()
        isActive = false
        isHidden = true
        isUserInteractionEnabled = false
        piece = nil
        pins = []
        pinLayers.values.forEach { $0.removeFromSuperlayer() }
        pinLayers = [:]
    }

    private func layoutPins() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let live = Set(pins.map(\.id))
        for (id, dot) in pinLayers where !live.contains(id) {
            dot.removeFromSuperlayer()
            pinLayers[id] = nil
        }
        let size = Self.pinScreenDiameter / safeScale
        for pin in pins {
            let ring = pinLayers[pin.id] ?? {
                let ring = Self.makePinRing()
                layer.addSublayer(ring)
                pinLayers[pin.id] = ring
                return ring
            }()
            ring.frame = CGRect(x: pin.point.x - size / 2, y: pin.point.y - size / 2, width: size, height: size)
            Self.layOut(ring: ring, diameter: size, scale: safeScale)
        }
    }

    /// **A pin is a hollow ring** (owner, Dec 5, PUPPET_WARP.md §8 Q7): a pink band on a white halo with
    /// nothing inside it, so the line the pin holds shows through its centre. Only the band is drawn; the
    /// grab reach (`pinScreenReach`) is unchanged.
    private static func makePinRing() -> CALayer {
        let ring = CALayer()
        for color in [UIColor.white, UIColor.systemPink] {
            let band = CAShapeLayer()
            band.fillColor = nil
            band.strokeColor = color.cgColor
            ring.addSublayer(band)
        }
        return ring
    }

    private static func layOut(ring: CALayer, diameter: CGFloat, scale: CGFloat) {
        guard let bands = ring.sublayers as? [CAShapeLayer], bands.count == 2 else { return }
        // The band's middle sits half the halo in from the edge, so the halo ends at the pin's diameter.
        let inset = pinScreenHaloWidth / 2 / scale
        let path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: diameter, height: diameter)
            .insetBy(dx: inset, dy: inset), transform: nil)
        for (band, width) in zip(bands, [pinScreenHaloWidth, pinScreenRingWidth]) {
            band.frame = ring.bounds
            band.path = path
            band.lineWidth = width / scale
        }
    }

    private func movePin(_ id: PuppetRig.PinID, to point: CGPoint) {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
        pins[index].point = point
        layoutPins()
    }

    // MARK: - Hit testing

    /// The pin nearest `point` within reach, if any.
    func pin(near point: CGPoint) -> PuppetRig.PinID? {
        pins.map { ($0.id, hypot($0.point.x - point.x, $0.point.y - point.y)) }
            .filter { $0.1 <= pinReach }
            .min { $0.1 < $1.1 }?.0
    }

    /// Pins first, then the inside of the piece; everything else is somebody else's touch.
    func claimsTouch(at point: CGPoint) -> Bool {
        guard isActive, !isHidden, isUserInteractionEnabled else { return false }
        return pin(near: point) != nil || piece?.contains(point) == true
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        claimsTouch(at: point) ? self : nil
    }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard touch == nil, let first = touches.first else { return }
        let point = first.location(in: self)
        touch = Touch(touch: first, start: point, grabbed: pin(near: point))
        onTouchDown?()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        guard var current = touch, touches.contains(current.touch) else { return }
        let point = current.touch.location(in: self)
        if !current.travelled {
            guard hypot(point.x - current.start.x, point.y - current.start.y) * safeScale > Self.dragScreenSlop
            else { return }
            current.travelled = true
            // A drag from a pin moves it; from anywhere else on the piece it drops one there first (Q2).
            current.dragging = current.grabbed ?? dropPin(at: current.start)
        }
        touch = current
        guard let id = current.dragging else { return }
        movePin(id, to: point)
        onDrag?(id, point)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        guard let current = touch, touches.contains(current.touch) else { return }
        if !current.travelled {
            // A tap: on a pin it removes the pin, anywhere else on the piece it drops one.
            if let id = current.grabbed {
                pins.removeAll { $0.id == id }
                layoutPins()
                onRemove?(id)
            } else {
                _ = dropPin(at: current.start)
            }
        }
        endTouch()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        guard let current = touch, touches.contains(current.touch) else { return }
        endTouch()
    }

    private func dropPin(at point: CGPoint) -> PuppetRig.PinID? {
        guard let id = onDrop?(point) else { return nil }
        if !pins.contains(where: { $0.id == id }) { pins.append(PuppetPin(id: id, point: point)) }
        layoutPins()
        return id
    }

    /// The touch is over — a drag stays where it was let go; a cancelled tap did nothing.
    private func endTouch() {
        guard touch != nil else { return }
        touch = nil
        onTouchUp?()
    }

    // MARK: - Test seam

    /// The pins' drawn frames, in canvas points.
    var drawnPins: [(id: PuppetRig.PinID, frame: CGRect)] {
        pins.compactMap { pin in pinLayers[pin.id].map { (pin.id, $0.frame) } }
    }
}
