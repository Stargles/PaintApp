import CoreGraphics
import Foundation

/// **The Move tool's two modes on a 3D layer** (FIGURE_3D.md §5.8 item 2; owner, Dec 7): **Move and Rotate** (the
/// default) puts the gizmo on the selected object; **Pose** shows its joint dots, and rings round a tapped joint.
/// The orbit, the roll, the pan, the pinch, the rail and the camera buttons work the same in both.
nonisolated enum Scene3DMode: String, CaseIterable {
    case moveRotate, pose
}

/// **What a one-finger press on the 3D view took hold of** (§5.3, §5.8): a joint's dot, or one of the handles.
nonisolated enum Scene3DGrab: Equatable {
    case joint(String)
    case handle(Scene3DGizmo.Handle)
}

/// **The on-canvas handles** (§5.8 items 3–4; the owner's reference picture): the gizmo at the selected object's
/// root joint (a figure's hips: its middle, clear of the bar where the feet are not, and the point it turns about) —
/// three axis arrows (X red, Y green, Z blue, the world's axes, as Blender's default), three rings about the
/// same axes and a centre — and, in Pose, three rings round the tapped joint, one per free axis of its own frame
/// (Bend, Side, Twist). Canvas chrome a fixed size on screen, never rendered into the layer.
///
/// Pure numbers, so a logic test reaches every rule: `Basis` is worked out on the `3D view` lane with the picture and
/// lands with it (SCHEDULER rule 10), `shapes` and `handle(at:)` draw and pick from it on main, and the drags
/// (`moved`, `slid`, `turned`) are closed-form maths on the placement or the angle the drag began with.
nonisolated enum Scene3DGizmo {
    enum Handle: String, CaseIterable, Hashable {
        case moveX, moveY, moveZ, turnX, turnY, turnZ, centre
        /// A tapped joint's rings (Pose): its Bend, Side and Twist.
        case bend, side, twist

        var isArrow: Bool { self == .moveX || self == .moveY || self == .moveZ }
        var isRing: Bool { !isArrow && self != .centre }

        /// 0, 1, 2 for the world's X, Y, Z (the object's handles) — nil for the centre and a joint's rings.
        var worldAxis: Int? {
            switch self {
            case .moveX, .turnX: return 0
            case .moveY, .turnY: return 1
            case .moveZ, .turnZ: return 2
            case .centre, .bend, .side, .twist: return nil
            }
        }

        /// The colour family: 0 red (X, Bend), 1 green (Y, Twist — the bone), 2 blue (Z, Side); nil the centre.
        var colour: Int? {
            switch self {
            case .bend: return 0
            case .twist: return 1
            case .side: return 2
            default: return worldAxis
            }
        }
    }

    // MARK: Sizes, in screen points (a fixed size at any zoom, as the dots are)

    /// An arrow's tip from the root, and where its shaft starts (clear of the centre).
    static let arrowLength: CGFloat = 84, arrowStart: CGFloat = 20
    /// The object's rings, and a joint's.
    static let ringRadius: CGFloat = 58, jointRingRadius: CGFloat = 46
    /// The centre handle's disc.
    static let centreRadius: CGFloat = 11
    /// How far from a handle (or a dot) a press still takes it: Puppet's pins' reach (§5.3).
    static let reach: CGFloat = 22
    /// An arrow foreshortened below this fraction of its length points (nearly) at the eye: it is not drawn or picked.
    static let minimumArrowFraction: CGFloat = 0.2
    /// Points a ring is drawn and picked through.
    static let ringSamples = 48

    /// **Where the handles are, as one picture sees them**: the world point they stand on (`anchor`) and its canvas
    /// point, and each handle's axis in the view's space (x right, y up, z toward the eye; unit length). The handles
    /// a mode shows and nothing else.
    struct Basis: Equatable {
        var anchor: Engine3D.Vec3
        var origin: CGPoint
        var axes: [Handle: Engine3D.Vec3]
        /// The handle a drag holds: drawn alone, so the artist sees what moves.
        var held: Handle? = nil

        var handles: [Handle] { Handle.allCases.filter { axes[$0] != nil } }
    }

    /// **The object's gizmo** (Move and Rotate): at `figure`'s root joint, the world's three axes for the arrows and
    /// the rings, and the centre. Nil when the root is behind the eye.
    static func object(_ figure: Scene3DFigure, camera: Engine3D.Camera, canvas: Engine3D.CanvasSize) -> Basis? {
        let anchor = root(of: figure)
        guard let origin = camera.project(anchor, canvas: canvas) else { return nil }
        let view = camera.viewMatrix
        var axes: [Handle: Engine3D.Vec3] = [.centre: Engine3D.Vec3(0, 0, 1)]
        for (arrow, ring, world) in [(Handle.moveX, Handle.turnX, Engine3D.Vec3(1, 0, 0)),
                                     (.moveY, .turnY, Engine3D.Vec3(0, 1, 0)), (.moveZ, .turnZ, Engine3D.Vec3(0, 0, 1))] {
            let seen = Engine3D.normalize(view.transformDirection(world))
            axes[arrow] = seen
            axes[ring] = seen
        }
        return Basis(anchor: anchor, origin: CGPoint(x: CGFloat(origin.point.x), y: CGFloat(origin.point.y)), axes: axes)
    }

    /// The world point of `figure`'s root joint (the skeleton's first, the hips), posed and placed.
    static func root(of figure: Scene3DFigure) -> Engine3D.Vec3 {
        let skeleton = figure.skeleton
        let model = skeleton.forwardKinematics(skeleton.clamped(figure.poseAngles))
        return figure.placement.matrix.transformPoint(model.first?.transformPoint(.zero) ?? .zero)
    }

    /// **A tapped joint's rings** (Pose; §5.8 item 4, Q16): at the joint, about the axes its three angles turn —
    /// Bend about its frame's X, Side about Z once bent, Twist about the bone once bent and leaned (`JointAngles`
    /// composes `Bend · Side · Twist`) — only the axes its box leaves free. Nil for a joint the figure lacks or behind
    /// the eye.
    static func joint(_ name: String, of figure: Scene3DFigure, camera: Engine3D.Camera,
                      canvas: Engine3D.CanvasSize) -> Basis? {
        let skeleton = figure.skeleton
        guard let index = skeleton.index(named: name) else { return nil }
        let joint = skeleton.joints[index]
        let pose = skeleton.clamped(figure.poseAngles)
        let model = skeleton.forwardKinematics(pose)
        let frame = figure.placement.matrix * (joint.parent.map { model[$0] } ?? .identity) * joint.rest.matrix
        let anchor = frame.transformPoint(.zero)
        guard let origin = camera.project(anchor, canvas: canvas) else { return nil }
        let a = pose[index]
        let bent = frame * Engine3D.Quat(axis: Engine3D.Vec3(1, 0, 0), degrees: a.bend).matrix
        let leaned = bent * Engine3D.Quat(axis: Engine3D.Vec3(0, 0, 1), degrees: a.side).matrix
        let view = camera.viewMatrix
        var axes: [Handle: Engine3D.Vec3] = [:]
        for (handle, limit, axis) in [(Handle.bend, joint.limits.bend, frame.transformDirection(Engine3D.Vec3(1, 0, 0))),
                                      (.side, joint.limits.side, bent.transformDirection(Engine3D.Vec3(0, 0, 1))),
                                      (.twist, joint.limits.twist, leaned.transformDirection(Engine3D.Vec3(0, 1, 0)))]
        where !limit.isFixed {
            axes[handle] = Engine3D.normalize(view.transformDirection(Engine3D.normalize(axis)))
        }
        guard !axes.isEmpty else { return nil }
        return Basis(anchor: anchor, origin: CGPoint(x: CGFloat(origin.point.x), y: CGFloat(origin.point.y)), axes: axes)
    }

    // MARK: Drawing and picking (main, from the landed basis)

    /// **Each handle as canvas points**, `unit` canvas points to a screen point: an arrow its shaft (start, tip), a
    /// ring its closed loop, the centre its one point. An arrow pointing at the eye is left out. While a drag holds a
    /// handle, only that one.
    static func shapes(_ basis: Basis, unit: CGFloat) -> [(handle: Handle, points: [CGPoint])] {
        let o = basis.origin
        func screen(_ v: Engine3D.Vec3, _ length: CGFloat) -> CGPoint {
            CGPoint(x: o.x + CGFloat(v.x) * length * unit, y: o.y - CGFloat(v.y) * length * unit)
        }
        return basis.handles.filter { basis.held == nil || basis.held == $0 }.compactMap {
            handle -> (handle: Handle, points: [CGPoint])? in
            guard let axis = basis.axes[handle] else { return nil }
            if handle == .centre { return (handle, [o]) }
            if handle.isArrow {
                guard CGFloat(hypot(axis.x, axis.y)) >= minimumArrowFraction else { return nil }
                return (handle, [screen(axis, arrowStart), screen(axis, arrowLength)])
            }
            // A ring: the circle about `axis`, seen as the view sees it (its depth dropped).
            let helper = abs(axis.x) < 0.9 ? Engine3D.Vec3(1, 0, 0) : Engine3D.Vec3(0, 1, 0)
            let u = Engine3D.normalize(Engine3D.cross(axis, helper)), v = Engine3D.cross(axis, u)
            let radius = handle.worldAxis == nil ? jointRingRadius : ringRadius
            let points = (0...ringSamples).map { i -> CGPoint in
                let t = Float(i) / Float(ringSamples) * 2 * .pi
                return screen(u * cos(t) + v * sin(t), radius)
            }
            return (handle, points)
        }
    }

    /// **The handle a press at `point` takes** (canvas points): the centre when it lands on its disc, else the handle
    /// whose drawn shape is nearest within `reach` screen points (the dots' 22 pt, §5.8 item 3).
    static func handle(at point: CGPoint, in basis: Basis, unit: CGFloat, reach: CGFloat) -> (Handle, CGFloat)? {
        var best: (Handle, CGFloat)?
        for (handle, points) in shapes(basis, unit: unit) {
            let distance: CGFloat
            if handle == .centre {
                let d = hypot(point.x - points[0].x, point.y - points[0].y)
                if d <= (centreRadius + 4) * unit { return (.centre, d) }
                continue
            }
            distance = zip(points, points.dropFirst()).map { segmentDistance(point, $0, $1) }.min() ?? .infinity
            if distance <= reach * unit, distance < (best?.1 ?? .infinity) { best = (handle, distance) }
        }
        return best
    }

    /// **Where a press takes `handle`**, as the artist would aim (the label's point for a UI test): an arrow three
    /// quarters along its shaft, the centre itself, a ring where it is farthest from every other handle.
    static func grabPoint(_ handle: Handle, in basis: Basis, unit: CGFloat) -> CGPoint? {
        let all = shapes(basis, unit: unit)
        guard let own = all.first(where: { $0.handle == handle })?.points else { return nil }
        if handle == .centre { return own[0] }
        let candidates = handle.isArrow
            ? [CGPoint(x: own[0].x + (own[1].x - own[0].x) * 0.75, y: own[0].y + (own[1].y - own[0].y) * 0.75)]
            : Array(own.dropLast())
        func separation(_ p: CGPoint) -> CGFloat {
            all.filter { $0.handle != handle }.map { other in
                other.points.count == 1 ? hypot(p.x - other.points[0].x, p.y - other.points[0].y)
                    : zip(other.points, other.points.dropFirst()).map { segmentDistance(p, $0, $1) }.min() ?? .infinity
            }.min() ?? .infinity
        }
        return candidates.filter { self.handle(at: $0, in: basis, unit: unit, reach: reach)?.0 == handle }
            .max { separation($0) < separation($1) }
    }

    static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let (dx, dy) = (b.x - a.x, b.y - a.y)
        let length = dx * dx + dy * dy
        let t = length > 0 ? min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / length, 0), 1) : 0
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    // MARK: The drags (main: closed form on the numbers the drag began with)

    /// **An arrow's drag**: the object slides along world axis `axis` so the point of the arrow's line (through
    /// `anchor`) under the finger when it went down stays under it — the line's nearest point to the finger's ray at
    /// `from` and at `now` (canvas points). Unmoved while the axis points along the line of sight.
    static func moved(_ start: Engine3D.Placement, along axis: Int, through anchor: Engine3D.Vec3, from: CGPoint,
                      to now: CGPoint, camera: Engine3D.Camera, canvas: Engine3D.CanvasSize) -> Engine3D.Placement {
        var direction = Engine3D.Vec3(0, 0, 0)
        direction[axis] = 1
        func along(_ point: CGPoint) -> Float? {
            let ray = camera.ray(through: Engine3D.Vec2(Float(point.x), Float(point.y)), canvas: canvas)
            let d = Engine3D.normalize(ray.direction), w = anchor - ray.origin
            let b = Engine3D.dot(direction, d), denominator = 1 - b * b
            guard denominator > 1e-4 else { return nil }
            return (b * Engine3D.dot(d, w) - Engine3D.dot(direction, w)) / denominator
        }
        guard let a = along(from), let b = along(now) else { return start }
        var placed = start
        placed.position += direction * (b - a)
        return placed
    }

    /// **The centre's drag**: the object moves in the plane through `anchor` facing the view, so the anchor follows
    /// the finger (`Scene3DLiveEngine.dragged`, the dots' mapping).
    static func slid(_ start: Engine3D.Placement, through anchor: Engine3D.Vec3, from: CGPoint, to now: CGPoint,
                     camera: Engine3D.Camera, canvas: Engine3D.CanvasSize) -> Engine3D.Placement {
        var placed = start
        placed.position += Scene3DLiveEngine.dragged(anchor, from: from, to: now, camera: camera, canvas: canvas)
        return placed
    }

    /// **How far a ring's drag swept**, in degrees, from `last` to `now` round `centre` (canvas points): positive
    /// anticlockwise as the artist sees it, the short way (a drag sums its steps, so it may go round and round).
    static func swept(from last: CGPoint, to now: CGPoint, around centre: CGPoint) -> Float {
        let a = atan2(-(last.y - centre.y), last.x - centre.x), b = atan2(-(now.y - centre.y), now.x - centre.x)
        var turn = b - a
        if turn > .pi { turn -= 2 * .pi }
        if turn < -.pi { turn += 2 * .pi }
        return Float(turn * 180 / .pi)
    }

    /// **A ring's turn** in degrees about its axis: the sweep the artist sees, right-handed about an axis toward the
    /// eye and the other way about one pointing away (`towardEye`, the axis's view-space z).
    static func turn(swept degrees: Float, towardEye: Float) -> Float { towardEye >= 0 ? degrees : -degrees }

    /// **An object's ring**: `start` turned `degrees` about world axis `axis` through `pivot` (the ring's centre, which
    /// stays where it is) — the turn read back as yaw, pitch and roll nearest the ones it began with
    /// (`Quat.yawPitchRoll(nearest:)`, the free view's reading), so the numbers a key eases between stay smooth.
    static func turned(_ start: Engine3D.Placement, about axis: Int, by degrees: Float,
                       around pivot: Engine3D.Vec3) -> Engine3D.Placement {
        var direction = Engine3D.Vec3(0, 0, 0)
        direction[axis] = 1
        let turn = Engine3D.Quat(axis: direction, degrees: degrees)
        let q = turn * Engine3D.Quat.yawPitchRoll(start.yaw, start.pitch, start.roll)
        var placed = start
        placed.position = pivot + turn.rotate(start.position - pivot)
        (placed.yaw, placed.pitch, placed.roll) = q.yawPitchRoll(nearest: (start.yaw, start.pitch, start.roll))
        return placed
    }

    /// **A joint's ring** (Pose; Q16): `degrees` more on the ring's angle, the box kept (`Rig.setting`).
    static func turned(_ figure: Scene3DFigure, joint name: String, _ ring: Handle, by degrees: Float,
                       from start: Engine3D.JointAngles) -> Scene3DFigure {
        let skeleton = figure.skeleton
        guard let index = skeleton.index(named: name) else { return figure }
        var angles = start
        switch ring {
        case .bend: angles.bend += degrees
        case .side: angles.side += degrees
        case .twist: angles.twist += degrees
        default: return figure
        }
        let pose = Engine3D.Rig(skeleton).setting(index, to: angles, in: figure.poseAngles)
        return figure.posing(pose, placement: figure.placement)
    }
}

// MARK: - Mirror (Q15)

nonisolated extension Scene3DFigure {
    /// **Mirror, in Pose** (Q15's recommendation): the pose flipped left to right — each left joint takes its right
    /// partner's angles and the other way round, and every angle's Side and Twist reverse (the right side is the left
    /// mirrored, `Content3D.mirror`), so the turn and the lean of the spine reverse too. Where it stands and which way
    /// it faces are kept.
    func mirroredPose() -> Scene3DFigure {
        let names = Set(skeleton.joints.map(\.name))
        var figure = self
        figure.pose = [:]
        for (name, angles) in pose {
            figure.pose[Self.partner(name, in: names)] = Content3D.mirror(angles)
        }
        figure.pose = figure.pose.filter { $0.value != .zero }
        return figure
    }

    /// **Mirror, in Move and Rotate** (Q15): the figure as its reflection across the middle of `shot` — the plane
    /// through the shot's pivot holding its line of sight and its up — so where it stands and which way it faces
    /// mirror with the pose: `M · T · R · S · Mx`, with `Mx` the figure's own left–right mirror (its pose flipped).
    func mirrored(across shot: Engine3D.Camera) -> Scene3DFigure {
        var figure = mirroredPose()
        let normal = Engine3D.normalize(shot.worldMatrix.transformDirection(Engine3D.Vec3(1, 0, 0)))
        func reflect(_ v: Engine3D.Vec3) -> Engine3D.Vec3 { v - 2 * Engine3D.dot(v, normal) * normal }
        let p = placement
        figure.placement.position = shot.pivot + reflect(p.position - shot.pivot)
        let turn = Engine3D.Quat.yawPitchRoll(p.yaw, p.pitch, p.roll)
        // M · R · Mx, column by column: Mx flips the figure's own x.
        let right = -reflect(turn.rotate(Engine3D.Vec3(1, 0, 0)))
        let up = reflect(turn.rotate(Engine3D.Vec3(0, 1, 0)))
        let back = reflect(turn.rotate(Engine3D.Vec3(0, 0, 1)))
        (figure.placement.yaw, figure.placement.pitch, figure.placement.roll) =
            Engine3D.Quat.yawPitchRoll(right: right, up: up, back: back, nearest: (p.yaw, p.pitch, p.roll))
        return figure
    }

    /// `elbowL` ↔ `elbowR`; a joint on the middle line (or with no partner) is its own.
    static func partner(_ name: String, in names: Set<String>) -> String {
        guard let last = name.last, last == "L" || last == "R", name.count > 1 else { return name }
        let other = String(name.dropLast()) + (last == "L" ? "R" : "L")
        return names.contains(other) ? other : name
    }
}
