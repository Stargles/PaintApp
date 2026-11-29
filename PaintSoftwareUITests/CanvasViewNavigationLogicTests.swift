import XCTest
import CoreGraphics

/// **Where two fingers put the canvas, and that the right-angle snap never moves it on its own** —
/// `CanvasViewNavigation`, BUGS.md "The canvas slides sideways". The owner's flight of Nov 29 (TODO (7))
/// showed his last four gestures commit turns 0.26° and 2.6° off square: the snap's clock had been
/// started at rest, so it had let go before the gesture began; and the same clock then drew the view
/// square for a second after each lift and let go mid-way through the next pan, which on his screen was
/// the picture sliding sideways under his hand. These assert what is *drawn*: the screen point a piece
/// of content lands on, through the same scale, turn and offset the coordinator writes to the layer.
final class CanvasViewNavigationLogicTests: XCTestCase {

    private let base = CGPoint(x: 540, y: 405)
    private let degree = CGFloat.pi / 180

    // MARK: - Drawing

    /// Where a point of the content (relative to the canvas's centre, before scale) is drawn.
    private func screen(_ content: CGPoint, _ view: CanvasViewNavigation) -> CGPoint {
        let c = cos(view.rotation), s = sin(view.rotation)
        let x = content.x * view.scale, y = content.y * view.scale
        return CGPoint(x: base.x + view.offset.width + x * c - y * s,
                       y: base.y + view.offset.height + x * s + y * c)
    }

    /// The point of the content drawn at `point`.
    private func content(at point: CGPoint, _ view: CanvasViewNavigation) -> CGPoint {
        let c = cos(view.rotation), s = sin(view.rotation)
        let x = point.x - base.x - view.offset.width, y = point.y - base.y - view.offset.height
        return CGPoint(x: (x * c + y * s) / view.scale, y: (-x * s + y * c) / view.scale)
    }

    private func centre(_ view: CanvasViewNavigation) -> CGPoint {
        CGPoint(x: base.x + view.offset.width, y: base.y + view.offset.height)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// The view the owner's flight was at as his last gestures began: zoomed out, square, the canvas's
    /// centre far below the screen.
    private func ownersView(rotation: CGFloat = 0) -> CanvasViewNavigation {
        CanvasViewNavigation(CanvasViewTransform(scale: 0.2983, rotation: Double(rotation),
                                                 offsetX: -12.58, offsetY: 389.76))
    }

    /// A gesture of `steps` movements over `seconds` from `time`: the fingers' centroid travels
    /// `pan`, and the gesture's turn goes from 0 to `turn` by `turnAt(step fraction)`.
    private func gesture(_ view: inout CanvasViewNavigation, from start: CGPoint, pan: CGVector,
                         turn: (CGFloat) -> CGFloat = { _ in 0 }, scale: CGFloat = 1,
                         from time: TimeInterval, seconds: TimeInterval, steps: Int = 60,
                         each: (CanvasViewNavigation, CGPoint) -> Void = { _, _ in }) {
        view.begin(fingersAt: start, contentOrigin: centre(view))
        for step in 1...steps {
            let f = CGFloat(step) / CGFloat(steps)
            let at = CGPoint(x: start.x + pan.dx * f, y: start.y + pan.dy * f)
            view.move(fingersAt: at, scale: 1 + (scale - 1) * f, turn: turn(f),
                      at: time + seconds * Double(f))
            each(view, at)
        }
    }

    // MARK: - A pan

    /// **The owner's case**: the view is just off square — 2.6°, where his flight left it — and two fingers
    /// pan it for well over the snap's second without turning. The turn never changes and the content
    /// under the fingers never leaves them, during the pan, across the lift, and at rest.
    func testAPanJustOffSquareKeepsItsTurnAndTheContentUnderTheFingers() {
        let offSquare: CGFloat = 0.0460
        var view = ownersView(rotation: offSquare)
        let fingers = CGPoint(x: 840, y: 410)
        let held = content(at: fingers, view)
        // A second content point well away from the fingers: a turn about them would carry it sideways
        // even while the point under the centroid stayed put.
        let far = content(at: CGPoint(x: 200, y: 700), view)
        let farOnScreen = screen(far, view)
        let pan = CGVector(dx: 120, dy: -60)
        gesture(&view, from: fingers, pan: pan, from: 10, seconds: 1.6) { view, at in
            XCTAssertEqual(view.rotation, offSquare, accuracy: 1e-9, "a pan that does not turn turns the view")
            XCTAssertLessThan(self.distance(self.screen(held, view), at), 0.01,
                              "the content under the fingers left them (\(self.screen(held, view)) vs \(at))")
        }
        let atLift = (screen(held, view), screen(far, view))
        XCTAssertLessThan(distance(atLift.1, CGPoint(x: farOnScreen.x + pan.dx, y: farOnScreen.y + pan.dy)), 0.01,
                          "content away from the fingers moved other than with the pan")
        view.end()
        XCTAssertEqual(view.rotation, offSquare, accuracy: 1e-9, "the lift turned the view")
        XCTAssertLessThan(distance(screen(held, view), atLift.0), 0.01, "the lift moved the content under the fingers")
        XCTAssertLessThan(distance(screen(far, view), atLift.1), 0.01, "the lift moved the picture")
    }

    // MARK: - The snap

    /// A turn into the zone shows the quarter turn, about the fingers, until it has stayed in the zone a
    /// second; then it follows the fingers again — and what it then settles on is what stays drawn.
    func testATurnNearSquareSnapsAboutTheFingersThenLetsGoAfterASecond() {
        var view = ownersView()
        let fingers = CGPoint(x: 840, y: 410)
        let held = content(at: fingers, view)
        let settle = 2.6 * degree
        var square = 0.0, free = 0.0
        // Into the zone in the first tenth of the gesture, then held there.
        gesture(&view, from: fingers, pan: CGVector(dx: 30, dy: 0), turn: { min($0 * 10, 1) * settle },
                from: 20, seconds: 1.5, steps: 150) { view, at in
            XCTAssertLessThan(self.distance(self.screen(held, view), at), 0.01,
                              "the snap turned the view about something other than the fingers")
            if abs(view.rotation) < 1e-9 { square += 1 } else { free += 1 }
        }
        // 1.5 s at 150 steps: the first step is 20.01 and the turn is non-zero from it; the snap lets go
        // after 1 s in the zone, so the last third of the steps follow the fingers.
        XCTAssertEqual(square, 100, accuracy: 2, "steps drawn square while in the zone for under a second")
        XCTAssertEqual(free, 50, accuracy: 2, "steps following the fingers once the snap let go")
        XCTAssertEqual(view.rotation, settle, accuracy: 1e-9)
        let atLift = screen(held, view)
        view.end()
        XCTAssertEqual(view.rotation, settle, accuracy: 1e-9, "the turn the artist settled on is the one kept")
        XCTAssertLessThan(distance(screen(held, view), atLift), 0.01, "the lift moved the picture")
    }

    /// **The snap's clock is the gesture's**: a turn into the zone snaps however long the canvas rested
    /// before it — the flight's gesture at 80.98 s began 4.7 s after the last lift and never snapped.
    func testATurnAfterALongRestStillSnaps() {
        var view = ownersView()
        let fingers = CGPoint(x: 840, y: 410)
        // A first gesture that snaps square and lifts.
        gesture(&view, from: fingers, pan: .zero, turn: { $0 * 3 * self.degree }, from: 0, seconds: 0.3)
        XCTAssertEqual(view.rotation, 0, accuracy: 1e-9)
        view.end()
        // Five seconds later, a turn into the zone for half a second.
        gesture(&view, from: fingers, pan: .zero, turn: { $0 * 3 * self.degree }, from: 5, seconds: 0.5) { view, _ in
            XCTAssertEqual(view.rotation, 0, accuracy: 1e-9, "a turn into the zone after a rest did not snap")
        }
    }

    /// Out of the zone and back in again snaps again, with a clock of its own.
    func testLeavingTheZoneAndComingBackSnapsAgain() {
        var view = ownersView()
        let fingers = CGPoint(x: 840, y: 410)
        // 2° for 1.2 s (the snap lets go after its second), out to 10°, and back to 2° for 0.3 s — under
        // a second in the zone again, so square throughout. Steps of 0.03 s never land on a boundary.
        let path: [(TimeInterval, CGFloat)] = stride(from: 0.01, through: 1.2, by: 0.03).map { ($0, 2) }
            + [(1.25, 10)] + stride(from: 1.3, through: 1.6, by: 0.03).map { ($0, 2) }
        view.begin(fingersAt: fingers, contentOrigin: centre(view))
        for (time, turn) in path {
            view.move(fingersAt: fingers, scale: 1, turn: turn * degree, at: time)
            let free = turn == 10 || (time < 1.25 && time - 0.01 > CanvasViewNavigation.snapRelease)
            XCTAssertEqual(view.rotation, free ? turn * degree : 0, accuracy: 1e-9, "at \(time) s, turned \(turn)°")
        }
    }

    // MARK: - The owner's flight, replayed

    /// **His last four gestures, through `CanvasTouchCore` and the view** — each finger from where it
    /// landed to where it lifted, at the times it did, interpolated at 120 Hz (the flight keeps only
    /// landings and lifts). At every movement the content under the fingers' centroid stays under it,
    /// nothing drawn changes from a lift to the next landing, the pan that did not turn (83.96 s)
    /// keeps its turn, and the 0.5 s turn at 82.70 s, which the flight committed 2.6° off square because
    /// the snap had let go at rest, lands square.
    func testTheOwnersLastGesturesKeepTheContentUnderTheFingers() {
        struct Finger { let id: Int; let lands: TimeInterval; let from: CGPoint; let lifts: TimeInterval; let to: CGPoint }
        let fingers = [
            Finger(id: 1714, lands: 80.86, from: CGPoint(x: 890, y: 328), lifts: 81.74, to: CGPoint(x: 908, y: 279)),
            Finger(id: 1715, lands: 80.86, from: CGPoint(x: 861.5, y: 517), lifts: 81.73, to: CGPoint(x: 840.5, y: 569)),
            Finger(id: 1716, lands: 82.70, from: CGPoint(x: 766, y: 237.5), lifts: 83.23, to: CGPoint(x: 966, y: 251)),
            Finger(id: 1717, lands: 82.70, from: CGPoint(x: 740, y: 580.5), lifts: 83.20, to: CGPoint(x: 874, y: 632)),
            Finger(id: 1718, lands: 83.96, from: CGPoint(x: 914, y: 217.5), lifts: 84.60, to: CGPoint(x: 921, y: 227.5)),
            Finger(id: 1719, lands: 84.00, from: CGPoint(x: 866.5, y: 594), lifts: 84.58, to: CGPoint(x: 864, y: 663.5)),
            Finger(id: 1720, lands: 85.27, from: CGPoint(x: 924, y: 199.5), lifts: 85.85, to: CGPoint(x: 953.5, y: 198)),
            Finger(id: 1721, lands: 85.30, from: CGPoint(x: 869.5, y: 652), lifts: 85.83, to: CGPoint(x: 895.5, y: 639.5))
        ]
        var core = CanvasTouchCore()
        var view = ownersView()
        var held: CGPoint?
        var atRest: (scale: CGFloat, rotation: CGFloat, offset: CGSize)?
        var navigations = 0, moves = 0
        var rotationAtBegin: CGFloat = 0
        var turnedInGesture = false
        var commits: [CGFloat] = []
        var down = Set<Int>()
        for tick in 0...(6 * 120) {
            let time = 80.80 + Double(tick) / 120
            let contacts = fingers.filter { $0.lands <= time && time < $0.lifts }.map { finger in
                let f = CGFloat((time - finger.lands) / (finger.lifts - finger.lands))
                return CanvasTouchCore.Contact(id: finger.id, kind: .finger,
                                               point: CGPoint(x: finger.from.x + (finger.to.x - finger.from.x) * f,
                                                              y: finger.from.y + (finger.to.y - finger.from.y) * f))
            }
            let ids = Set(contacts.map(\.id))
            let ends = Dictionary(uniqueKeysWithValues: down.subtracting(ids).map { ($0, CanvasTouchCore.End.lifted) })
            down = ids
            for event in core.update(contacts, ends: ends, at: time) {
                switch event {
                case .navigationBegan(let centroid):
                    if let atRest {
                        XCTAssertEqual(view.scale, atRest.scale, "the view changed at rest")
                        XCTAssertEqual(view.rotation, atRest.rotation, "the view turned at rest")
                        XCTAssertEqual(view.offset, atRest.offset, "the view moved at rest")
                    }
                    navigations += 1
                    view.begin(fingersAt: centroid, contentOrigin: centre(view))
                    held = content(at: centroid, view)
                    rotationAtBegin = view.rotation
                    turnedInGesture = false
                case .navigationRebased(let centroid):
                    view.rebase(fingersAt: centroid, contentOrigin: centre(view))
                    held = content(at: centroid, view)
                case .navigationMoved(let centroid, let scale, let turn):
                    moves += 1
                    view.move(fingersAt: centroid, scale: scale, turn: turn, at: time)
                    turnedInGesture = turnedInGesture || turn != 0
                    if !turnedInGesture {
                        XCTAssertEqual(view.rotation, rotationAtBegin, "at \(time) s a gesture that has not turned turned the view")
                    }
                    if let held {
                        XCTAssertLessThan(distance(screen(held, view), centroid), 0.01,
                                          "at \(time) s the content under the fingers left them")
                    }
                case .navigationEnded:
                    let before = (view.scale, view.rotation, view.offset)
                    view.end()
                    XCTAssertEqual(view.rotation, before.1, "the lift at \(time) s turned the view")
                    XCTAssertEqual(view.offset.width, before.2.width, accuracy: 1e-9, "the lift at \(time) s moved the view")
                    XCTAssertEqual(view.offset.height, before.2.height, accuracy: 1e-9, "the lift at \(time) s moved the view")
                    atRest = (view.scale, view.rotation, view.offset)
                    commits.append(view.rotation)
                default: break
                }
            }
        }
        XCTAssertEqual(navigations, 4, "the replay's four gestures each moved the view")
        XCTAssertGreaterThan(moves, 150)
        XCTAssertEqual(commits.count, 4)
        XCTAssertEqual(commits.map { abs($0) }.max() ?? 1, 0, accuracy: 1e-9,
                       "every gesture of the replay lands square (commits \(commits))")
    }
}
