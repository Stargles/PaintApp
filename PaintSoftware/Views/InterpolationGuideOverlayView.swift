import UIKit

/// **The interpolation guides on the canvas** (INTERPOLATION_V2 §12 R4): the playhead's span's guides,
/// dashed, with a dot where each starts (the object in the key before) and a ring where it lands, plus the
/// one under the pen, solid. Interpolate mode only (`CanvasManager.guidesAtPlayhead`).
///
/// Chrome over every layer, never ink: a guide is not in any cel. **It takes no touch** — guide capture is
/// `StrokeCanvasView`'s, like every other canvas drag, and nothing here can be grabbed — so it costs the
/// canvas's touch routing nothing (`CanvasTouchOwner` never sees it).
///
/// Main-thread work is a `CGPath` of a guide's points (tens to hundreds) when they change: no pixels.
final class InterpolationGuideOverlayView: CanvasPlaneView {

    /// Line widths and dots are screen points, so a guide reads the same at any zoom.
    var canvasScale: CGFloat = 1 {
        didSet { if canvasScale != oldValue, canvasScale > 0 { redraw() } }
    }

    private var guides: [[CGPoint]] = []
    private var live: [CGPoint] = []

    private let guideLayer = CAShapeLayer()
    private let endsLayer = CAShapeLayer()
    private let landingLayer = CAShapeLayer()
    private let liveLayer = CAShapeLayer()

    private static let lineWidth: CGFloat = 2.5
    private static let dashes: [CGFloat] = [8, 5]
    private static let dotRadius: CGFloat = 5

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        // Dashed: a guide sits over the artist's own lines, and a solid line of any colour reads as ink.
        for shape in [guideLayer, liveLayer] {
            shape.fillColor = UIColor.clear.cgColor
            shape.lineJoin = .round
            shape.lineCap = .round
        }
        guideLayer.strokeColor = UIColor.systemTeal.withAlphaComponent(0.9).cgColor
        liveLayer.strokeColor = UIColor.systemTeal.cgColor
        endsLayer.fillColor = UIColor.systemTeal.cgColor
        endsLayer.strokeColor = UIColor.white.cgColor
        landingLayer.fillColor = UIColor.white.cgColor
        landingLayer.strokeColor = UIColor.systemTeal.cgColor
        for shape in [guideLayer, endsLayer, landingLayer, liveLayer] { layer.addSublayer(shape) }
        // What a UI test reads: how many guides are drawn (the value), never a glyph.
        isAccessibilityElement = true
        accessibilityIdentifier = "canvas.interpolationGuides"
        accessibilityValue = "0"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// What to draw: the committed guides and the one under the pen (empty when none), canvas points.
    /// Cheap to call every pass: it redraws only when either changed.
    func update(guides newGuides: [[CGPoint]], live newLive: [CGPoint]) {
        guard newGuides != guides || newLive != live else { return }
        guides = newGuides
        live = newLive
        redraw()
    }

    private func redraw() {
        let unit = 1 / max(canvasScale, 0.01)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let paths = CGMutablePath(), starts = CGMutablePath(), landings = CGMutablePath()
        let r = Self.dotRadius * unit
        for points in guides where points.count >= 2 {
            paths.addLines(between: points)
            starts.addEllipse(in: CGRect(x: points[0].x - r, y: points[0].y - r, width: 2 * r, height: 2 * r))
            let end = points[points.count - 1]
            landings.addEllipse(in: CGRect(x: end.x - r, y: end.y - r, width: 2 * r, height: 2 * r))
        }
        guideLayer.path = paths
        guideLayer.lineWidth = Self.lineWidth * unit
        guideLayer.lineDashPattern = Self.dashes.map { NSNumber(value: Double($0 * unit)) }
        endsLayer.path = starts
        endsLayer.lineWidth = unit
        landingLayer.path = landings
        landingLayer.lineWidth = 2 * unit
        let livePath = CGMutablePath()
        if live.count >= 2 { livePath.addLines(between: live) }
        liveLayer.path = livePath
        liveLayer.lineWidth = Self.lineWidth * unit
        CATransaction.commit()
        isHidden = guides.isEmpty && live.isEmpty
        accessibilityValue = "\(guides.count)"
    }
}
