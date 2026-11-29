import CoreGraphics
import Foundation

/// **Where the artist has put the view of the canvas, and where two fingers are taking it** — the
/// scale, turn and offset the canvas is drawn at, as a baseline the last gesture left (`committed…`) and
/// what the fingers add to it while they are down (`live…`). `CanvasTouchCore` says what the fingers
/// did; this says where that puts the picture. The coordinator draws `scale`, `rotation` and `offset`
/// and nothing else, so what is drawn at rest is exactly what was committed.
///
/// **The content under the fingers stays under them** — every movement is measured from a hold
/// (`ViewportAnchor`), taken as the view begins to follow and again whenever the fingers change, so the
/// content is scaled and turned about the fingers' centroid, never the canvas's own centre.
///
/// **The turn snaps to a right angle near one, like Procreate's**: once the fingers have turned the
/// view, a turn within `snapZone` of a quarter turn shows the quarter turn, until it has stayed in the
/// zone for `snapRelease` — then it follows the fingers again, so the artist can settle just off square.
/// The snap is the gesture's: it is decided once per movement and kept, its clock starts when that
/// gesture's turn enters the zone, and a view at rest is never snapped. A snap decided at rest would
/// draw a turn the artist settled just off square as square once the fingers lift: the picture swings
/// about the canvas's centre, often far off screen, so under the hand it slides sideways — and swings
/// back the moment the next gesture lets the snap go (BUGS.md, "The canvas slides sideways").
struct CanvasViewNavigation {

    /// How close to a quarter turn the view snaps to it, and how long the turn stays in the zone before
    /// the snap lets go.
    static let snapZone: CGFloat = 5 * .pi / 180
    static let snapRelease: TimeInterval = 1

    private(set) var committedScale: CGFloat = 1
    private(set) var committedRotation: CGFloat = 0
    private(set) var committedOffset: CGSize = .zero

    private(set) var liveScale: CGFloat = 1
    /// The gesture's turn as it is drawn — with the snap applied.
    private(set) var liveRotation: CGFloat = 0
    private(set) var liveOffset: CGSize = .zero

    /// The point under the fingers' centroid as the view began to follow them, or as the fingers changed,
    /// and the view it was held at.
    private struct Hold {
        let anchor: ViewportAnchor
        let contentOrigin: CGPoint
        let scale: CGFloat
        let rotation: CGFloat
        let offset: CGSize
    }
    private var hold: Hold?

    private struct Snap {
        /// The fingers have turned the view in this gesture: a pan alone never snaps.
        var turned = false
        var inZoneSince: TimeInterval?
    }
    private var snap = Snap()

    /// The view as drawn: scale before the fit, turn in radians, offset of the canvas's centre in points.
    var scale: CGFloat { committedScale * liveScale }
    var rotation: CGFloat { committedRotation + liveRotation }
    var offset: CGSize {
        CGSize(width: committedOffset.width + liveOffset.width, height: committedOffset.height + liveOffset.height)
    }
    /// Fingers are moving the view.
    var isFollowingFingers: Bool { hold != nil }

    init() {}

    /// The view a document was saved with.
    init(_ saved: CanvasViewTransform) {
        committedScale = max(CGFloat(saved.scale), 0.01)
        committedRotation = CGFloat(saved.rotation)
        committedOffset = CGSize(width: saved.offsetX, height: saved.offsetY)
    }

    /// The document's record of the view.
    var record: CanvasViewTransform {
        CanvasViewTransform(scale: committedScale, rotation: committedRotation,
                            offsetX: committedOffset.width, offsetY: committedOffset.height)
    }

    /// Moves the view at rest — the text session's follow.
    mutating func pan(by delta: CGSize) {
        committedOffset.width += delta.width
        committedOffset.height += delta.height
    }

    /// The view begins to follow fingers whose centroid is at `centroid`; `contentOrigin` is where the
    /// canvas's centre is drawn now.
    mutating func begin(fingersAt centroid: CGPoint, contentOrigin: CGPoint) {
        snap = Snap()
        rebase(fingersAt: centroid, contentOrigin: contentOrigin)
    }

    /// The fingers moving the view are not the ones they were: the same content, now held here.
    mutating func rebase(fingersAt centroid: CGPoint, contentOrigin: CGPoint) {
        hold = Hold(anchor: ViewportAnchor(fingers: centroid, contentOrigin: contentOrigin),
                    contentOrigin: contentOrigin, scale: liveScale, rotation: rotation, offset: liveOffset)
    }

    /// The fingers are at `centroid`, and the gesture has scaled the view by `scale` and turned it by
    /// `turn` since it began. `time` is any monotonic clock, in seconds.
    mutating func move(fingersAt centroid: CGPoint, scale: CGFloat, turn: CGFloat, at time: TimeInterval) {
        guard let hold else { return }
        liveScale = scale
        liveRotation = snapped(committedRotation + turn, turned: turn != 0, at: time) - committedRotation
        // After the scale and turn it places the content by, or the content slips by one event.
        let origin = hold.anchor.contentOrigin(fingersAt: centroid, scale: liveScale / hold.scale,
                                               rotation: rotation - hold.rotation)
        liveOffset = CGSize(width: hold.offset.width + origin.x - hold.contentOrigin.x,
                            height: hold.offset.height + origin.y - hold.contentOrigin.y)
    }

    /// Folds the gesture into the baseline as the last finger lifts. The view drawn does not change.
    mutating func end() {
        // No upper bound on zoom; the tiny floor only guards against a pinch's fingers crossing.
        committedScale = max(committedScale * liveScale, 0.01)
        committedRotation = rotation
        committedOffset = offset
        liveScale = 1
        liveRotation = 0
        liveOffset = .zero
        hold = nil
        snap = Snap()
    }

    /// The turn the view shows for a raw turn of `raw`.
    private mutating func snapped(_ raw: CGFloat, turned: Bool, at time: TimeInterval) -> CGFloat {
        snap.turned = snap.turned || turned
        guard snap.turned else { return raw }
        let quarterTurn = CGFloat.pi / 2
        let nearest = (raw / quarterTurn).rounded() * quarterTurn
        guard abs(raw - nearest) < Self.snapZone else {
            snap.inZoneSince = nil
            return raw
        }
        let since = snap.inZoneSince ?? time
        snap.inZoneSince = since
        return time - since > Self.snapRelease ? raw : nearest
    }
}
