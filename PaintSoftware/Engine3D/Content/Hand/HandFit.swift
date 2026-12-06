import Foundation

/// One hand as a hand-pose recognizer reports it (FIGURE_3D.md §7, §8): Apple's Vision on iOS, MediaPipe
/// Hands on Android or Windows. A platform's source fills this in, and `HandFit` turns it into a pose,
/// so nothing platform-specific reaches the engine.
nonisolated struct HandObservation: Equatable, Sendable {
    static let pointCount = 21

    /// 21 points in normalised image coordinates (0…1, x right, **y up**): the wrist, then each finger
    /// thumb to little, base to tip — thumb CMC, MP, IP, tip; the others MCP (knuckle), PIP, DIP, tip.
    var points: [Engine3D.Vec2]
    /// One a point, 0…1.
    var confidence: [Float]
    /// Left or right, when the platform reports it.
    var chirality: Content3D.Side?
    /// The image's width over its height, so the normalised coordinates can be made square.
    var imageAspect: Float
    /// The photo's focal length in image heights (focal length in pixels over the height in pixels), when
    /// known — from the photo's metadata. Nil assumes `HandFit.assumedFocalLength`.
    var focalLength: Float?
}

/// **The hand from 21 points** (FIGURE_3D.md §8, H2): which hand it is, how it is turned and where it is
/// in front of the camera, and every finger joint's angles — a `Hand` pose. Plain Swift over the engine.
///
/// 1. **Palm.** The wrist and the four finger knuckles are nearly rigid and lie in one plane. Their
///    weak-perspective fit is closed form and leaves two tilts of the plane (the Necker pair); both are
///    tried. Palm-on and palm-away is the mirror of left and right: the platform's chirality settles it,
///    and without one both hands are fitted and the closer kept.
/// 2. **Fingers.** On the fitted palm each finger is searched over its limit box, bone by bone: the
///    limits force a bend's direction (fingers curl toward the palm), and the DIP follows ⅔ of the PIP.
/// 3. **Polish.** `BoxLeastSquares` moves the turn, the position and the 20 finger angles together to
///    bring the projected joints onto the points through a pinhole camera, each point weighted by its
///    confidence, inside every joint's box; a light pull keeps each DIP near ⅔ of its PIP and an
///    undecided finger toward the relaxed shape.
///
/// A point below `confidenceFloor` is ignored and its whole finger takes the relaxed preset's angles.
/// Fewer than three confident palm points (wrist and knuckles) is no fit.
nonisolated enum HandFit {
    typealias Vec2 = Engine3D.Vec2
    typealias Vec3 = Engine3D.Vec3
    typealias Mat4 = Engine3D.Mat4
    typealias Angles = Engine3D.JointAngles
    typealias Finger = Hand.Finger

    /// A point below this confidence is ignored.
    static let confidenceFloor: Float = 0.3
    /// A phone's main camera (about 26 mm, 35 mm-equivalent) on a 4:3 photo's height, in image heights:
    /// the focal length assumed when the photo does not say.
    static let assumedFocalLength: Float = 1.0
    /// The DIP's share of the PIP's bend (§8).
    static let dipShare: Float = 2.0 / 3.0
    /// The polish's pulls, in palm lengths a degree: the DIP toward ⅔ of the PIP, and every fitted angle
    /// toward the relaxed shape — weak enough that any point the camera can see outweighs them.
    static let dipPull: Float = 0.0005
    static let relaxedPull: Float = 0.00005

    /// The fitted hand.
    struct Result: Equatable, Sendable {
        var side: Content3D.Side
        /// The hand's node space (`Hand.skeleton`, the wrist at its origin) into the camera's: the camera
        /// at the origin looking down −Z, +Y up, in metres.
        var rotation: Engine3D.Quat
        var position: Vec3
        /// One a joint of `Hand.skeleton(size, side)`: the wrist at zero (the turn holds it), the fingers fitted.
        var angles: [Angles]
        /// The fingers that took the relaxed shape because a point of theirs was below the floor.
        var relaxed: Set<Finger>
        /// The root-mean-square distance from each confident point to its fitted joint, in the photo's palm
        /// lengths.
        var error: Float

        var placement: Engine3D.Placement { Engine3D.Placement(position: position, rotation: rotation) }
    }

    /// The point index of `finger`'s `k`th point (0 the knuckle or the thumb's CMC … 3 the tip).
    static func landmark(_ finger: Finger, _ k: Int) -> Int { 1 + 4 * finger.ordinal + k }

    /// Fits `observation` to a hand of `size`; nil when fewer than three palm points are confident.
    static func fit(_ observation: HandObservation, size: Hand.Dimensions) -> Result? {
        guard observation.points.count == HandObservation.pointCount,
              observation.confidence.count == HandObservation.pointCount else { return nil }
        let image = observation.points.map { Vec2(($0.x - 0.5) * observation.imageAspect, $0.y - 0.5) }
        let confident = observation.confidence.map { $0 >= confidenceFloor }
        let relaxed = Set(Finger.allCases.filter { finger in (0..<4).contains { !confident[landmark(finger, $0)] } })
        let palm = ([0] + [Finger.index, .middle, .ring, .little].map { landmark($0, 0) }).filter { confident[$0] }
        guard palm.count >= 3 else { return nil }
        let focal = observation.focalLength ?? assumedFocalLength
        let weights = observation.confidence.map { $0.squareRoot() }

        var best: (result: Result, cost: Double)?
        for side in observation.chirality.map({ [$0] }) ?? Content3D.Side.allCases {
            let model = Model(size, side)
            guard let starts = model.palmStarts(image, palm, weights: weights, focal: focal) else { continue }
            for start in starts {
                let problem = Problem(model, image: image, weights: weights, confident: confident, relaxed: relaxed,
                                      focal: focal, scale: start.palmLength)
                // The palm alone through the pinhole, then each finger on it from its best few starts, then all.
                var x = start.global + Finger.allCases.flatMap { Problem.relaxedParameters($0, side) }
                x = problem.holding(x, free: 0..<Problem.globalCount, fitting: []).solver.solve(from: x).x
                for finger in Finger.allCases where problem.fitted.contains(finger) {
                    let o = Problem.offset(finger), stage = problem.holding(x, free: o..<(o + 4), fitting: [finger])
                    var kept: (x: [Float], cost: Double)?
                    for seed in stage.seeds(finger, x) {
                        var trial = x
                        trial.replaceSubrange(o..<(o + 4), with: seed)
                        let solved = stage.solver.solve(from: trial)
                        if kept == nil || solved.cost < kept!.cost { kept = solved }
                    }
                    x = kept?.x ?? x
                }
                let solved = problem.solver.solve(from: x)
                if best == nil || solved.cost < best!.cost {
                    best = (problem.result(solved.x), solved.cost)
                }
            }
        }
        return best?.result
    }
}

nonisolated extension Hand.Finger {
    var ordinal: Int { Self.allCases.firstIndex(of: self)! }
}

// MARK: The hand's points

nonisolated extension HandFit {
    /// The hand's 21 points as a function of its finger angles: each finger's chain from the wrist, with
    /// the engine's own joint frames and angle convention (`Skeleton.forwardKinematics` gives the same).
    struct Model {
        let side: Content3D.Side
        let skeleton: Engine3D.Skeleton
        /// The wrist joint's frame at zero angles, and each finger's three joints' rest frames and indices.
        let wrist: Mat4
        let rests: [[Mat4]]
        let joints: [[Int]]
        /// Each finger's last bone, from its joint to the tip.
        let tipLength: [Float]
        /// The wrist's point and each finger's knuckle (the thumb's CMC) in the hand's space: rigid on the palm.
        let wristPoint: Vec3
        let knuckles: [Vec3]

        init(_ size: Hand.Dimensions, _ side: Content3D.Side) {
            let skeleton = Hand.skeleton(size, side), wrist = skeleton.joints[0].rest.matrix
            let layout = Hand.layout(size, side, wrist: .zero, parent: nil)
            self.side = side
            self.skeleton = skeleton
            self.wrist = wrist
            var rests = [[Mat4]](), joints = [[Int]](), tips = [Float]()
            for finger in Finger.allCases {
                let indices = (1...3).map { skeleton.index(named: Hand.joint(finger, $0, side))! }
                joints.append(indices)
                rests.append(indices.map { skeleton.joints[$0].rest.matrix })
                let distal = layout[indices[2]]
                tips.append(Engine3D.length(distal.end - distal.frame.transformPoint(.zero)))
            }
            self.rests = rests
            self.joints = joints
            tipLength = tips
            wristPoint = wrist.transformPoint(.zero)
            knuckles = rests.map { (wrist * $0[0]).transformPoint(.zero) }
        }

        /// `finger`'s four points in the hand's space — knuckle, the next two joints, tip — at its three
        /// joints' `angles`.
        func points(_ finger: Finger, _ angles: [Angles]) -> [Vec3] {
            var m = wrist
            var points = [Vec3]()
            for k in 0..<3 {
                m = m * rests[finger.ordinal][k] * angles[k].rotation.matrix
                points.append(m.transformPoint(.zero))
            }
            points.append(m.transformPoint(Vec3(0, tipLength[finger.ordinal], 0)))
            return points
        }

        /// The two palm fits: the weak-perspective turn of the palm's plane onto the confident palm points,
        /// in both tilts, as the global parameters (rotation vector, position) and the palm's length in
        /// the image. Nil when the points are degenerate.
        func palmStarts(_ image: [Vec2], _ palm: [Int], weights: [Float], focal: Float)
            -> [(global: [Float], palmLength: Float)]? {
            let rest = knuckles
            func model(_ i: Int) -> Vec3 { i == 0 ? wristPoint : rest[(i - 1) / 4] }
            // The palm's plane: e1 wrist → middle knuckle, e2 across toward the index, e3 out of the palm's side.
            let e1 = Engine3D.normalize(rest[Finger.middle.ordinal] - wristPoint)
            let across = rest[Finger.index.ordinal] - rest[Finger.little.ordinal]
            let e2 = Engine3D.normalize(across - Engine3D.dot(across, e1) * e1)
            let e3 = Engine3D.cross(e1, e2)
            // u = A · (a, b) + t, weighted least squares.
            var normal = [[Double]](repeating: [0, 0, 0], count: 3)
            var rhs = [[Double]](repeating: [0, 0, 0], count: 2)
            for i in palm {
                let p = model(i) - wristPoint
                let row = [Double(Engine3D.dot(p, e1)), Double(Engine3D.dot(p, e2)), 1]
                let w = Double(weights[i] * weights[i])
                for a in 0..<3 {
                    for b in 0..<3 { normal[a][b] += w * row[a] * row[b] }
                    rhs[0][a] += w * row[a] * Double(image[i].x)
                    rhs[1][a] += w * row[a] * Double(image[i].y)
                }
            }
            guard let fx = Engine3D.BoxLeastSquares.solveSymmetric(normal, rhs[0]),
                  let fy = Engine3D.BoxLeastSquares.solveSymmetric(normal, rhs[1]) else { return nil }
            let a1 = SIMD2<Double>(fx[0], fy[0]), a2 = SIMD2<Double>(fx[1], fy[1]), t = SIMD2<Double>(fx[2], fy[2])
            // A = s·[c1 c2]'s top rows, c1 ⟂ c2 unit: k = 1/s² solves k²·det² − k·(p + q) + 1 = 0, the root
            // that leaves both columns' depths real.
            let p = (a1 * a1).sum(), q = (a2 * a2).sum(), m = (a1 * a2).sum()
            let det2 = max(p * q - m * m, 0)
            let k = det2 < 1e-12 * (p + q) * (p + q) ? 1 / max(p, q)
                : ((p + q) - max((p + q) * (p + q) - 4 * det2, 0).squareRoot()) / (2 * det2)
            guard k.isFinite, k > 0 else { return nil }
            let s = 1 / k.squareRoot()
            var starts = [(global: [Float], palmLength: Float)]()
            for sign in [1.0, -1.0] {
                var z1 = max(1 - k * p, 0).squareRoot() * sign, z2: Double
                if abs(z1) > 1e-4 {
                    z2 = -k * m / z1
                } else {
                    z2 = max(1 - k * q, 0).squareRoot() * sign
                    z1 = abs(z2) > 1e-4 ? -k * m / z2 : 0
                }
                let c1 = Engine3D.normalize(Vec3(Float(a1.x / s), Float(a1.y / s), Float(z1)))
                var c2 = Vec3(Float(a2.x / s), Float(a2.y / s), Float(z2))
                c2 = Engine3D.normalize(c2 - Engine3D.dot(c2, c1) * c1)
                let c3 = Engine3D.cross(c1, c2)
                // R maps e1, e2, e3 to c1, c2, c3: R = C · Bᵀ.
                let rotation = Content3D.rotation(of: Self.matrix(c1, c2, c3) * Self.matrix(e1, e2, e3).inverse)
                let depth = Float(Double(focal) / s)
                let origin = Vec3(Float(t.x) * depth / focal, Float(t.y) * depth / focal, -depth)
                let position = origin - rotation.rotate(wristPoint)
                starts.append((global: Self.rotationVector(rotation) + [position.x, position.y, position.z],
                               palmLength: Float(s) * Engine3D.length(rest[Finger.middle.ordinal] - wristPoint)))
            }
            return starts
        }

        static func matrix(_ x: Vec3, _ y: Vec3, _ z: Vec3) -> Mat4 {
            Mat4(columns: (Engine3D.Vec4(x.x, x.y, x.z, 0), Engine3D.Vec4(y.x, y.y, y.z, 0), Engine3D.Vec4(z.x, z.y, z.z, 0),
                           Engine3D.Vec4(0, 0, 0, 1)))
        }

        /// A unit quaternion's rotation vector (axis × radians) and back.
        static func rotationVector(_ q: Engine3D.Quat) -> [Float] {
            let q = q.w < 0 ? Engine3D.Quat(x: -q.x, y: -q.y, z: -q.z, w: -q.w) : q
            let v = Vec3(q.x, q.y, q.z), sine = Engine3D.length(v)
            guard sine > 1e-7 else { return [2 * v.x, 2 * v.y, 2 * v.z] }
            let r = v * (2 * atan2(sine, q.w) / sine)
            return [r.x, r.y, r.z]
        }

        static func rotation(_ r: Vec3) -> Engine3D.Quat {
            Engine3D.Quat(axis: r, degrees: Engine3D.length(r) * 180 / .pi)
        }
    }
}

// MARK: The fit

nonisolated extension HandFit {
    /// The polish's parameters, residuals and box. Parameters: the rotation vector (3), the wrist's
    /// position (3), then for each finger its first joint's Bend and Side and its next two joints' Bend.
    struct Problem {
        let model: Model
        let image: [Vec2]
        let weights: [Float]
        let confident: [Bool]
        let relaxed: Set<Finger>
        let focal: Float
        /// The palm's length in the image: residuals are in palm lengths.
        let scale: Float
        /// The fingers whose points the residuals hold: every finger not relaxed, or fewer while one stage
        /// fits only some.
        var fitted: Set<Finger>
        /// Each parameter's box: the joints' limits, a relaxed finger held at its shape, the hand in front of
        /// the camera.
        var lower: [Float], upper: [Float]

        init(_ model: Model, image: [Vec2], weights: [Float], confident: [Bool], relaxed: Set<Finger>, focal: Float, scale: Float) {
            self.model = model; self.image = image; self.weights = weights; self.confident = confident
            self.relaxed = relaxed; self.focal = focal; self.scale = scale
            fitted = Set(Finger.allCases).subtracting(relaxed)
            var lower = [Float](repeating: -.infinity, count: Self.globalCount)
            var upper = [Float](repeating: .infinity, count: Self.globalCount)
            upper[5] = -1e-3
            for finger in Finger.allCases {
                if relaxed.contains(finger) {
                    let held = Self.relaxedParameters(finger, model.side)
                    lower += held
                    upper += held
                    continue
                }
                let limits = model.joints[finger.ordinal].map { model.skeleton.joints[$0].limits }
                for axis in [limits[0].bend, limits[0].side, limits[1].bend, limits[2].bend] {
                    switch axis {
                    case .free: lower.append(-.infinity); upper.append(.infinity)
                    case .range(let l, let u): lower.append(l); upper.append(u)
                    }
                }
            }
            self.lower = lower
            self.upper = upper
        }

        static let globalCount = 6

        static func offset(_ finger: Finger) -> Int { globalCount + 4 * finger.ordinal }

        func angles(_ finger: Finger, _ x: [Float]) -> [Angles] {
            let o = Self.offset(finger)
            return [Angles(bend: x[o], side: x[o + 1]), Angles(bend: x[o + 2]), Angles(bend: x[o + 3])]
        }

        static func relaxedParameters(_ finger: Finger, _ side: Content3D.Side) -> [Float] {
            let shape = Hand.Shape(.relaxed).angles(side)
            let a = (1...3).map { shape[Hand.joint(finger, $0, side)]! }
            return [a[0].bend, a[0].side, a[1].bend, a[2].bend]
        }

        /// Hand space → camera space for the global parameters.
        func global(_ x: [Float]) -> Mat4 {
            Mat4.translation(Vec3(x[3], x[4], x[5])) * Model.rotation(Vec3(x[0], x[1], x[2])).matrix
        }

        func project(_ p: Vec3, _ g: Mat4) -> Vec2 {
            let c = g.transformPoint(p)
            return Vec2(c.x, c.y) * (focal / max(-c.z, 1e-6))
        }

        /// The residuals: the wrist and every knuckle (rigid on the palm) when confident, then each fitted
        /// finger's three moving points and its pulls. A relaxed finger's segment is empty.
        func residuals(_ x: [Float]) -> [Float] {
            let g = global(x)
            var r = rigid(g)
            for finger in Finger.allCases { r += segment(finger, x, g) }
            return r
        }

        func rigid(_ g: Mat4) -> [Float] {
            var r = [Float]()
            func add(_ i: Int, _ p: Vec3) {
                guard confident[i] else { return }
                let d = (project(p, g) - image[i]) * (weights[i] / scale)
                r += [d.x, d.y]
            }
            add(0, model.wristPoint)
            for finger in Finger.allCases { add(landmark(finger, 0), model.knuckles[finger.ordinal]) }
            return r
        }

        func segment(_ finger: Finger, _ x: [Float], _ g: Mat4) -> [Float] {
            guard fitted.contains(finger) else { return [] }
            let points = model.points(finger, angles(finger, x))
            var r = [Float]()
            for k in 1...3 {
                let i = landmark(finger, k)
                let d = (project(points[k], g) - image[i]) * (weights[i] / scale)
                r += [d.x, d.y]
            }
            let o = Self.offset(finger), rest = Self.relaxedParameters(finger, model.side)
            if finger != .thumb { r.append(HandFit.dipPull * (x[o + 3] - HandFit.dipShare * x[o + 2])) }
            for c in 0..<4 { r.append(HandFit.relaxedPull * (x[o + c] - rest[c])) }
            return r
        }

        /// The Jacobian: a finger's parameters move only its own segment, so each is differenced alone.
        func jacobian(_ x: [Float], _ r: [Float]) -> [[Float]] {
            let g = global(x)
            var columns = [[Float]]()
            for j in 0..<Self.globalCount {
                guard lower[j] < upper[j] else { columns.append([Float](repeating: 0, count: r.count)); continue }
                var moved = x
                moved[j] += Self.steps[j]
                columns.append(zip(residuals(moved), r).map { ($0 - $1) / Self.steps[j] })
            }
            var start = rigid(g).count
            for finger in Finger.allCases {
                let base = segment(finger, x, g)
                for c in 0..<4 {
                    let j = Self.offset(finger) + c
                    var column = [Float](repeating: 0, count: r.count)
                    if !base.isEmpty, lower[j] < upper[j] {
                        var moved = x
                        let h: Float = moved[j] + 0.05 > upper[j] ? -0.05 : 0.05
                        moved[j] += h
                        for (k, v) in segment(finger, moved, g).enumerated() { column[start + k] = (v - base[k]) / h }
                    }
                    columns.append(column)
                }
                start += base.count
            }
            return columns
        }

        static let steps: [Float] = [1e-3, 1e-3, 1e-3, 1e-4, 1e-4, 1e-4]

        var solver: Engine3D.BoxLeastSquares {
            Engine3D.BoxLeastSquares(residuals: residuals, jacobian: jacobian, lower: lower, upper: upper)
        }

        /// This problem with every parameter outside `free` held where `x` has it, its residuals holding only
        /// the `fitting` fingers' points.
        func holding(_ x: [Float], free: Range<Int>, fitting: Set<Finger>) -> Problem {
            var p = self
            p.fitted = fitting.intersection(fitted)
            for j in x.indices where !free.contains(j) {
                p.lower[j] = x[j]
                p.upper[j] = x[j]
            }
            return p
        }

        /// A finger's starts on the fitted palm (§8 step 2): its first two joints searched together over
        /// their box every 10° for the next two points, the best three local minima kept — a finger seen
        /// edge-on fits two ways — and its last joint searched every 5° for the tip on each, its best two minima kept.
        func seeds(_ finger: Finger, _ x: [Float]) -> [[Float]] {
            let g = global(x), o = Self.offset(finger)
            func values(_ j: Int, _ by: Float) -> [Float] {
                guard lower[j] < upper[j] else { return [lower[j]] }
                return Array(stride(from: lower[j], through: upper[j], by: by))
            }
            func miss(_ a: [Angles], _ ks: [Int]) -> Float {
                let points = model.points(finger, a)
                return ks.reduce(0) { sum, k in
                    let d = project(points[k], g) - image[landmark(finger, k)]
                    return sum + (d * d).sum()
                }
            }
            let b1 = values(o, 10), s1 = values(o + 1, 10), b2 = values(o + 2, 10)
            var grid = [[[Float]]](repeating: [[Float]](repeating: [Float](repeating: 0, count: b2.count), count: s1.count),
                                   count: b1.count)
            for i in b1.indices {
                for j in s1.indices {
                    for k in b2.indices {
                        grid[i][j][k] = miss([Angles(bend: b1[i], side: s1[j]), Angles(bend: b2[k]), .zero], [1, 2])
                    }
                }
            }
            var minima = [(miss: Float, i: Int, j: Int, k: Int)]()
            for i in b1.indices {
                for j in s1.indices {
                    for k in b2.indices {
                        let m = grid[i][j][k]
                        var lowest = true
                        for di in -1...1 {
                            for dj in -1...1 {
                                for dk in -1...1 where di != 0 || dj != 0 || dk != 0 {
                                    let (a, b, c) = (i + di, j + dj, k + dk)
                                    if b1.indices.contains(a), s1.indices.contains(b), b2.indices.contains(c), grid[a][b][c] < m { lowest = false }
                                }
                            }
                        }
                        if lowest { minima.append((m, i, j, k)) }
                    }
                }
            }
            let b3 = values(o + 3, 5)
            return minima.sorted { $0.miss < $1.miss }.prefix(3).flatMap { start -> [[Float]] in
                let a = [Angles(bend: b1[start.i], side: s1[start.j]), Angles(bend: b2[start.k])]
                let tip = b3.map { miss(a + [Angles(bend: $0)], [3]) }
                let lows = tip.indices.filter { k in (k == 0 || tip[k - 1] >= tip[k]) && (k == tip.count - 1 || tip[k + 1] >= tip[k]) }
                return lows.sorted { tip[$0] < tip[$1] }.prefix(2).map { [a[0].bend, a[0].side, a[1].bend, b3[$0]] }
            }
        }

        func result(_ x: [Float]) -> Result {
            var angles = [Angles](repeating: .zero, count: model.skeleton.joints.count)
            for finger in Finger.allCases {
                for (k, a) in self.angles(finger, x).enumerated() { angles[model.joints[finger.ordinal][k]] = a }
            }
            let g = global(x)
            var squares: Float = 0, count = 0
            func add(_ i: Int, _ p: Vec3) {
                guard confident[i] else { return }
                let d = (project(p, g) - image[i]) / scale
                squares += (d * d).sum()
                count += 1
            }
            add(0, model.wristPoint)
            for finger in Finger.allCases {
                let points = model.points(finger, self.angles(finger, x))
                add(landmark(finger, 0), points[0])
                if !relaxed.contains(finger) { for k in 1...3 { add(landmark(finger, k), points[k]) } }
            }
            let rotation = Model.rotation(Vec3(x[0], x[1], x[2]))
            return Result(side: model.side, rotation: rotation, position: Vec3(x[3], x[4], x[5]), angles: angles,
                          relaxed: relaxed, error: (squares / Float(max(count, 1))).squareRoot())
        }
    }
}
