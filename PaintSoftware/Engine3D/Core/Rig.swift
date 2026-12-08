import Foundation

nonisolated extension Engine3D {
    /// A run of joints the rig solves as one (§3.4): `joints` turn, each the parent of the next, and the
    /// solve moves one point — `offset` in the frame of `effector`, a child of the last joint. A chain is
    /// found by role (`Rig.chain(_:)`) or walked between any two joints of a skeleton with no roles.
    struct Chain: Equatable, Sendable {
        var joints: [Int]
        var effector: Int
        var offset: Vec3 = .zero
    }

    /// The chains every humanoid skeleton has, defined over roles so the same dots, pins and presets pose
    /// the mannequin and, later, an imported rig (§3.4, §5.3).
    enum RoleChain: String, CaseIterable, Sendable {
        /// Upper arm → forearm, moving the hand's joint: two bones, solved in closed form.
        case armL, armR
        /// Thigh → shin, moving the ankle: two bones, solved in closed form.
        case legL, legR
        /// Lower spine → chest, moving the neck's base: the chest dot.
        case spine
        /// Lower spine → chest → neck, moving the head's joint: the head dot.
        case head

        var roles: (joints: [JointRole], effector: JointRole) {
            switch self {
            case .armL: return ([.upperArmL, .lowerArmL], .handL)
            case .armR: return ([.upperArmR, .lowerArmR], .handR)
            case .legL: return ([.upperLegL, .lowerLegL], .footL)
            case .legR: return ([.upperLegR, .lowerLegR], .footR)
            case .spine: return ([.spine, .chest], .neck)
            case .head: return ([.spine, .chest, .neck], .head)
            }
        }
    }

    /// A chain held at a point: where its effector must be, in the space of the skeleton's node — a pin
    /// (§5.3) or the target of a drag.
    struct Goal: Equatable, Sendable {
        var chain: Chain
        var target: Vec3
    }

    /// A pin in the space the skeleton node's `Placement` lives in (its parent's; the world for a root
    /// node): it stays where it is while the node moves (§5.3).
    struct Pin: Equatable, Sendable {
        var chain: Chain
        var point: Vec3
    }

    /// **The rig solver** (§2 ruling 9, §5.3) over any skeleton: two-bone chains in closed form, longer
    /// chains by FABRIK, single joints set directly (FK), pins kept while the root moves. Every angle it
    /// returns is inside its joint's box (§2 ruling 10). Pure and deterministic: the same pose and goal
    /// give the same angles, and no solve creeps — a solve starts from the pose it is given and stops.
    struct Rig: Sendable {
        let skeleton: Skeleton
        /// A solve is done when its effector is this close (skeleton units).
        static let tolerance: Float = 1e-5
        static let fabrikIterations = 96

        init(_ skeleton: Skeleton) { self.skeleton = skeleton }

        // MARK: Chains

        /// The chain of `role`, or nil when the skeleton lacks one of its roles or they are not a parent
        /// line.
        func chain(_ role: RoleChain) -> Chain? {
            let (roles, effectorRole) = role.roles
            let joints = roles.compactMap(skeleton.index(of:))
            guard joints.count == roles.count, let effector = skeleton.index(of: effectorRole) else { return nil }
            let chain = Chain(joints: joints, effector: effector)
            return isParentLine(chain) ? chain : nil
        }

        /// The chain from `start` down to `effector` along parents, for a skeleton with no roles (a tail,
        /// a prop); nil when `start` is not an ancestor of `effector`.
        func chain(from start: Int, to effector: Int, offset: Vec3 = .zero) -> Chain? {
            var joints = [Int](), j = skeleton.joints[effector].parent
            while let k = j {
                joints.insert(k, at: 0)
                if k == start { return Chain(joints: joints, effector: effector, offset: offset) }
                j = skeleton.joints[k].parent
            }
            return nil
        }

        private func isParentLine(_ chain: Chain) -> Bool {
            let line = chain.joints + [chain.effector]
            return zip(line, line.dropFirst()).allSatisfy { skeleton.joints[$1].parent == $0 }
        }

        /// Where the chain's effector is for `pose`, in the skeleton node's space.
        func effector(_ chain: Chain, _ pose: [JointAngles]) -> Vec3 {
            skeleton.forwardKinematics(pose)[chain.effector].transformPoint(chain.offset)
        }

        // MARK: FK

        /// `pose` with `joint` set to `angles`, clamped to its box: the joint sliders (§5.3).
        func setting(_ joint: Int, to angles: JointAngles, in pose: [JointAngles]) -> [JointAngles] {
            var pose = pose
            pose[joint] = skeleton.joints[joint].limits.clamp(angles)
            return pose
        }

        // MARK: Solving

        /// `pose` with `chain`'s joints turned so its effector reaches `target` (the skeleton node's
        /// space), or the nearest point it can reach. A two-bone chain is solved in closed form, keeping
        /// the side its hinge bends to (§12 "IK pops"); any other chain by FABRIK with the boxes kept.
        ///
        /// `continuing`: `pose` is the answer for a target a short step away (a drag's last move), so a limb whose
        /// first joint is at its limit slides along it and stops there rather than swinging to a legal swivel on the
        /// far side (`aim`; ruling 22, the owner's Dec 7 recording). A fresh solve, or a jump, takes the nearest
        /// legal swivel wherever it is, so a target some legal pose reaches is reached.
        func solve(_ chain: Chain, to target: Vec3, from pose: [JointAngles], continuing: Bool = false) -> [JointAngles] {
            let pose = skeleton.clamped(pose)
            return isTwoBone(chain) ? twoBone(chain, target, pose, continuing: continuing) : fabrik(chain, target, pose)
        }

        /// Every goal solved, in a fixed order — chains nearer the root first, so a spine settles before
        /// the limbs that hang from it (§5.3: root, spine chain, then each limb against its pin).
        func solve(_ goals: [Goal], from pose: [JointAngles]) -> [JointAngles] {
            var pose = skeleton.clamped(pose)
            let ordered = goals.enumerated().sorted { (depth($0.element.chain.joints[0]), $0.offset) < (depth($1.element.chain.joints[0]), $1.offset) }
            for (_, goal) in ordered { pose = solve(goal.chain, to: goal.target, from: pose) }
            return pose
        }

        private func depth(_ joint: Int) -> Int {
            var d = 0, j = skeleton.joints[joint].parent
            while let k = j { d += 1; j = skeleton.joints[k].parent }
            return d
        }

        /// A chain the closed form solves whole: two joints, the second a hinge — its Side fixed, so its
        /// Bend alone sets the reach (Twist turns the bone about itself). An elbow, a knee.
        func isTwoBone(_ chain: Chain) -> Bool {
            chain.joints.count == 2 && skeleton.joints[chain.joints[1]].limits.side.isFixed
        }

        /// The elbow or knee dot (§5.3): a two-joint chain's plane swung about the line from its first
        /// joint to its effector so the middle joint comes round toward `point`; the effector does not
        /// move. Stops at the nearest legal swing.
        func swivel(_ chain: Chain, toward point: Vec3, from pose: [JointAngles]) -> [JointAngles] {
            guard isTwoBone(chain) else { return pose }
            let pose = skeleton.clamped(pose)
            let model = skeleton.forwardKinematics(pose)
            let (u, l) = (chain.joints[0], chain.joints[1])
            let base = model[u].transformPoint(.zero), middle = model[l].transformPoint(.zero)
            let axis = normalize(model[chain.effector].transformPoint(chain.offset) - base)
            func across(_ v: Vec3) -> Vec3 { v - dot(v, axis) * axis }
            let m = across(middle - base), p = across(point - base)
            guard length(m) > 1e-6, length(p) > 1e-6, length(axis) > 0 else { return pose }
            let angle = atan2(dot(cross(m, p), axis), dot(m, p)) * 180 / .pi
            let frame = restFrame(u, model)
            let localAxis = frame.inverse.transformDirection(axis)
            let current = pose[u].rotation
            // The full swing if it is legal, else the legal swing nearest it on the way there.
            for step in stride(from: 0, through: 100, by: 1) {
                let psi = angle * (1 - Float(step) / 100)
                let reading = Self.legalReading(Quat(axis: localAxis, degrees: psi) * current, skeleton.joints[u].limits, near: pose[u])
                if reading.violation == 0 {
                    var out = pose
                    out[u] = reading.angles
                    return out
                }
            }
            return pose
        }

        /// The root moved toward `position` — the pelvis dot (§5.3) — as far as every pin can still be
        /// reached, then every pinned chain re-solved to its pin. Out of reach, the root stops at full
        /// stretch (or full fold) rather than tearing a limb. `placement` is the skeleton node's; pins are in
        /// its space. A pin already out of reach does not hold the root still: it moves as far as no pin
        /// goes further out.
        func movingRoot(_ placement: Placement, to position: Vec3, pose: [JointAngles],
                        pins: [Pin]) -> (placement: Placement, pose: [JointAngles]) {
            let pose = skeleton.clamped(pose)
            let model = skeleton.forwardKinematics(pose)
            func moved(_ t: Float) -> Placement {
                var moved = placement
                moved.position = placement.position + t * (position - placement.position)
                return moved
            }
            // First the cheap test, each limb's reach as a distance from its first joint.
            func shortfall(_ t: Float) -> Float {
                let moved = moved(t)
                return pins.map { pin in
                    let base = moved.matrix.transformPoint(model[pin.chain.joints[0]].transformPoint(.zero))
                    let reach = self.reach(pin.chain, pose)
                    let d = length(pin.point - base) / moved.scale
                    return max(d - reach.upperBound, reach.lowerBound - d, 0)
                }.max() ?? 0
            }
            // Then the solve itself, for what a distance cannot see: a limb's first joint unable to aim it
            // there (a hip pushed down past its foot).
            func solved(_ t: Float) -> (pose: [JointAngles], miss: Float) {
                let toModel = moved(t).matrix.inverse
                let goals = pins.map { Goal(chain: $0.chain, target: toModel.transformPoint($0.point)) }
                let solved = solve(goals, from: pose)
                return (solved, goals.map { length(effector($0.chain, solved) - $0.target) }.max() ?? 0)
            }
            let reachable = shortfall(0) + Self.tolerance
            var t = Self.last(upTo: 1, samples: 64, iterations: 40) { shortfall($0) <= reachable }
            let held = solved(0).miss + Self.pinTolerance
            var result = solved(t)
            if result.miss > held {
                t = Self.last(upTo: t, samples: 16, iterations: 24) { solved($0).miss <= held }
                result = solved(t)
            }
            return (moved(t), result.pose)
        }

        /// How close a pinned effector must stay to its pin while the root moves.
        static let pinTolerance: Float = 1e-4

        /// The furthest `t` in 0…`end` up to which `ok` holds: `end` if it holds there, else the last point
        /// before the first sample where it fails, found by bisection.
        private static func last(upTo end: Float, samples: Int, iterations: Int, _ ok: (Float) -> Bool) -> Float {
            if ok(end) { return end }
            var lo: Float = 0, hi = end
            for k in 1...samples where !ok(end * Float(k) / Float(samples)) {
                lo = end * Float(k - 1) / Float(samples); hi = end * Float(k) / Float(samples)
                break
            }
            for _ in 0..<iterations {
                let mid = (lo + hi) / 2
                if ok(mid) { lo = mid } else { hi = mid }
            }
            return lo
        }

        /// How near and how far the chain's effector can be from its first joint, within the boxes of the
        /// joints after the first (the first only aims). Closed form for a two-bone chain; the bones laid
        /// end to end, and nothing nearer, for any other.
        func reach(_ chain: Chain, _ pose: [JointAngles]) -> ClosedRange<Float> {
            if isTwoBone(chain) {
                let h = hinge(chain, pose)
                let distances = h.candidates(hint: pose[chain.joints[1]].bend).map(h.distance)
                return (distances.min() ?? 0)...(distances.max() ?? 0)
            }
            let model = skeleton.forwardKinematics(pose)
            let points = chain.joints.map { model[$0].transformPoint(.zero) } + [model[chain.effector].transformPoint(chain.offset)]
            return 0...zip(points, points.dropFirst()).map { length($1 - $0) }.reduce(0, +)
        }

        // MARK: Two bones, closed form

        /// A two-joint chain's reach as a function of the middle joint's Bend, its Side and Twist held:
        /// the effector lies at `p + Q·Rx(bend)·w` in the first joint's frame, so its squared distance from
        /// that joint is `a + 2(B cos bend + C sin bend)`.
        private struct Hinge {
            var a: Float, b: Float, c: Float
            var limit: AxisLimit

            func distance(_ bend: Float) -> Float {
                let r = radians(bend)
                return max(a + 2 * (b * cos(r) + c * sin(r)), 0).squareRoot()
            }

            /// Bends worth trying: the box's ends, and where the reach is greatest and least — every
            /// extreme of the distance over the box — as values inside the box when it has one.
            func candidates(hint: Float) -> [Float] {
                let phi = atan2(c, b) * 180 / .pi
                return fit([phi, phi + 180] + ends, hint: hint)
            }

            /// A limb at full stretch (or fully folded) has no bend side: its two solutions meet. So a bend
            /// that lands within `margin`° of either is kept that far on `current`'s side, if the box allows —
            /// the limb then comes back out of the stretch bending the way it went in (§12 "IK pops"), for a
            /// reach shorter by a ten-thousandth of the bones.
            func keepingSide(_ bend: Float, of current: Float, margin: Float = 0.5) -> Float {
                let phi = atan2(c, b) * 180 / .pi
                for extreme in [phi, phi + 180, phi - 180] where abs(bend - extreme) < margin && abs(current - extreme) > 1e-3 {
                    let kept = extreme + (current > extreme ? margin : -margin)
                    if fit([kept], hint: kept).first == kept { return kept }
                }
                return bend
            }

            /// The bends at which the effector is `d` from the first joint (none if it never is).
            func solutions(_ d: Float, hint: Float) -> [Float] {
                let r = (b * b + c * c).squareRoot()
                guard r > 1e-9 else { return [] }
                let k = (d * d - a) / 2 / r
                guard abs(k) <= 1 else { return [] }
                let phi = atan2(c, b) * 180 / .pi, alpha = acos(k) * 180 / .pi
                return fit([phi + alpha, phi - alpha], hint: hint)
            }

            private var ends: [Float] {
                if case .range(let lower, let upper) = limit { return [lower, upper] }
                return []
            }

            /// Each angle moved by whole turns into the box, or for a free axis next to `hint`; angles
            /// that cannot enter the box are dropped.
            private func fit(_ angles: [Float], hint: Float) -> [Float] {
                angles.compactMap { angle in
                    switch limit {
                    case .free:
                        return angle + 360 * ((hint - angle) / 360).rounded()
                    case .range(let lower, let upper):
                        return (-2...2).map { angle + 360 * Float($0) }.first { $0 >= lower - 1e-4 && $0 <= upper + 1e-4 }
                            .map { min(max($0, lower), upper) }
                    }
                }
            }
        }

        private func hinge(_ chain: Chain, _ pose: [JointAngles]) -> Hinge {
            let (_, l) = (chain.joints[0], chain.joints[1])
            let model = skeleton.forwardKinematics(pose)
            // The effector in the middle joint's frame, then before its Bend.
            let e = model[l].inverse.transformPoint(model[chain.effector].transformPoint(chain.offset))
            let held = JointAngles(bend: 0, side: pose[l].side, twist: pose[l].twist).rotation
            let w = held.rotate(e)
            let p = skeleton.joints[l].rest.translation
            let u = skeleton.joints[l].rest.rotation.conjugate.rotate(p)
            return Hinge(a: dot(p, p) + dot(w, w) + 2 * u.x * w.x, b: u.y * w.y + u.z * w.z, c: u.z * w.y - u.y * w.z,
                         limit: skeleton.joints[l].limits.bend)
        }

        private func twoBone(_ chain: Chain, _ target: Vec3, _ pose: [JointAngles], continuing: Bool) -> [JointAngles] {
            let (u, l) = (chain.joints[0], chain.joints[1])
            var pose = pose
            let frame = restFrame(u, skeleton.forwardKinematics(pose))
            let d = frame.inverse.transformPoint(target)
            // The middle joint's Bend: a solution that puts the effector at the target's distance, or — out
            // of reach — the legal bend whose distance is nearest it. Of two, the one nearer the current
            // bend comes first, and a tie (a straight limb) the positive side, the way the body bends
            // (§12 "IK pops"); the other is taken only if the first joint cannot aim the first legally.
            let h = hinge(chain, pose)
            let current = pose[l].bend
            func miss(_ bend: Float) -> Float { abs(h.distance(bend) - length(d)) }
            let options = (h.solutions(length(d), hint: current) + h.candidates(hint: current)).sorted { x, y in
                if abs(miss(x) - miss(y)) > 1e-6 { return miss(x) < miss(y) }
                if abs(abs(x - current) - abs(y - current)) > 1e-4 { return abs(x - current) < abs(y - current) }
                return x > y
            }
            guard let first = options.first else { return pose }
            var best: (pose: [JointAngles], violation: Float)?
            for bend in options where miss(bend) <= miss(first) + 1e-6 {
                var tried = pose
                tried[l].bend = h.keepingSide(bend, of: current)
                // The first joint aims the effector at the target with the least turn from where it is, so
                // the limb's plane does not jump; if that turn leaves the box, the legal swivel nearest it.
                let aimed = aim(u, chain, tried, at: d, frame: frame, continuing: continuing)
                tried[u] = skeleton.joints[u].limits.clamp(aimed.angles)
                if aimed.violation == 0 { return tried }
                if best == nil || aimed.violation < best!.violation { best = (tried, aimed.violation) }
            }
            return best!.pose
        }

        /// The first joint's angles that turn the chain's effector toward `d` (in the joint's frame before
        /// its own rotation): the least turn from the current one, else a legal swivel about `d` — with how far
        /// outside its box that still is.
        ///
        /// A fresh solve takes the nearest legal swivel, scanning both ways round. **`continuing`** (a drag's next
        /// small step) walks from the least turn each way about `d`, one degree at a time, only while the box is
        /// left by less: the limb slides along its limit to the nearest legal swivel joined to where it is, and
        /// where none is joined it stops at the limit (the hand then falls short of the finger) rather than
        /// jumping to a legal swivel on the far side. The owner's Dec 7 recording (an arm dragged backwards past
        /// the shoulder's bend limit) is that jump: the elbow swung 46 cm between two moves of the finger.
        private func aim(_ u: Int, _ chain: Chain, _ pose: [JointAngles], at d: Vec3, frame: Mat4,
                         continuing: Bool) -> (angles: JointAngles, violation: Float) {
            let model = skeleton.forwardKinematics(pose)
            let current = pose[u].rotation
            let reach = frame.inverse.transformPoint(model[chain.effector].transformPoint(chain.offset))
            guard length(d) > 1e-6, length(reach) > 1e-6 else { return (pose[u], 0) }
            let turned = Self.arc(reach, d) * current
            let limits = skeleton.joints[u].limits
            let axis = normalize(d)
            let start = Self.legalReading(turned, limits, near: pose[u])
            guard start.violation > 0 else { return start }
            guard continuing else {
                var best = start
                for step in 1...180 {
                    for psi in [Float(step), -Float(step)] {
                        let reading = Self.legalReading(Quat(axis: axis, degrees: psi) * turned, limits, near: pose[u])
                        if reading.violation < best.violation { best = reading }
                    }
                    if best.violation == 0 { break }
                }
                return best
            }
            var best = start, bestTurn = Float.infinity
            for sign: Float in [1, -1] {
                var here = start
                for step in 1...180 {
                    let reading = Self.legalReading(Quat(axis: axis, degrees: sign * Float(step)) * turned, limits,
                                                    near: here.angles)
                    guard reading.violation < here.violation - 1e-4 else { break }
                    here = reading
                    if reading.violation < best.violation - 1e-4
                        || (abs(reading.violation - best.violation) <= 1e-4 && Float(step) < bestTurn) {
                        best = reading
                        bestTurn = Float(step)
                    }
                    if reading.violation == 0 { break }
                }
            }
            return best
        }

        // MARK: FABRIK

        /// FABRIK (Aristidou and Lasenby 2011) with limit boxes: each pass lays the chain's points toward
        /// the target and back to its base keeping bone lengths, then turns each joint by the least turn
        /// that points its bone at its new point and clamps it to its box (§5.3), then sweeps once from the
        /// tip. The best pose any pass reached is returned, so more passes never make it worse.
        private func fabrik(_ chain: Chain, _ target: Vec3, _ start: [JointAngles]) -> [JointAngles] {
            var pose = start
            var best = (pose: pose, error: error(chain, pose, target))
            for _ in 0..<Self.fabrikIterations {
                if best.error <= Self.tolerance { break }
                let model = skeleton.forwardKinematics(pose)
                var points = chain.joints.map { model[$0].transformPoint(.zero) } + [model[chain.effector].transformPoint(chain.offset)]
                let lengths = zip(points, points.dropFirst()).map { length($1 - $0) }
                let base = points[0]
                if length(target - base) >= lengths.reduce(0, +) {
                    let direction = normalize(target - base)
                    for i in 1..<points.count { points[i] = points[i - 1] + lengths[i - 1] * direction }
                } else {
                    points[points.count - 1] = target
                    for i in stride(from: points.count - 2, through: 0, by: -1) {
                        points[i] = points[i + 1] + lengths[i] * normalize(points[i] - points[i + 1])
                    }
                    points[0] = base
                    for i in 1..<points.count {
                        points[i] = points[i - 1] + lengths[i - 1] * normalize(points[i] - points[i - 1])
                    }
                }
                for (i, j) in chain.joints.enumerated() {
                    let now = skeleton.forwardKinematics(pose)
                    let frame = restFrame(j, now)
                    let next = i + 1 < chain.joints.count ? now[chain.joints[i + 1]].transformPoint(.zero)
                        : now[chain.effector].transformPoint(chain.offset)
                    let to = frame.inverse.transformDirection(points[i + 1] - now[j].transformPoint(.zero))
                    pose[j] = skeleton.joints[j].limits.clamp(pointing(j, now[j].inverse.transformPoint(next), to, pose[j]))
                }
                // A sweep from the tip back (CCD): each joint turns the effector toward the target, inside
                // its box. Tight boxes stall FABRIK's point passes alone; the sweep carries it on.
                for j in chain.joints.reversed() {
                    let now = skeleton.forwardKinematics(pose)
                    let frame = restFrame(j, now), origin = now[j].transformPoint(.zero)
                    let to = frame.inverse.transformDirection(target - origin)
                    let point = now[j].inverse.transformPoint(now[chain.effector].transformPoint(chain.offset))
                    pose[j] = skeleton.joints[j].limits.clamp(pointing(j, point, to, pose[j]))
                }
                let e = error(chain, pose, target)
                if e < best.error { best = (pose, e) }
            }
            return best.pose
        }

        // MARK: Shared

        /// Joint `j`'s angles, nearest `current` inside its box, that turn `point` (in the joint's own
        /// frame) toward direction `to` (in its frame before its rotation) by Bend and Side alone, Twist
        /// held: a bone pointed at a point is not turned about itself, so repeated passes do not wind a
        /// twist into a spine. A direction Bend and Side cannot give with that Twist takes the least turn.
        private func pointing(_ j: Int, _ point: Vec3, _ to: Vec3, _ current: JointAngles) -> JointAngles {
            guard length(point) > 1e-6, length(to) > 1e-6 else { return current }
            let limits = skeleton.joints[j].limits
            // Rz(side) must give the point the target's x (Rx(bend) keeps x); Rx(bend) then turns its
            // (y, z) onto the target's.
            let p = normalize(JointAngles(twist: current.twist).rotation.rotate(point)), q = normalize(to)
            let r = (p.x * p.x + p.y * p.y).squareRoot()
            if r > 1e-6, abs(q.x) <= r {
                let alpha = atan2(p.y, p.x), spread = acos(min(max(q.x / r, -1), 1))
                let readings = [spread - alpha, -spread - alpha].map { side -> JointAngles in
                    let y = sin(side) * p.x + cos(side) * p.y
                    let bend = atan2(q.z, q.y) - atan2(p.z, y)
                    return JointAngles(bend: bend * 180 / .pi, side: side * 180 / .pi, twist: current.twist)
                }
                return Self.best(of: readings, limits, near: current).angles
            }
            let from = current.rotation.rotate(point)
            return Self.legalReading(Self.arc(from, to) * current.rotation, limits, near: current).angles
        }

        /// A joint's frame at zero angles: its parent's posed frame times its rest.
        private func restFrame(_ joint: Int, _ model: [Mat4]) -> Mat4 {
            (skeleton.joints[joint].parent.map { model[$0] } ?? .identity) * skeleton.joints[joint].rest.matrix
        }

        private func error(_ chain: Chain, _ pose: [JointAngles], _ target: Vec3) -> Float {
            length(effector(chain, pose) - target)
        }

        /// The least rotation taking direction `a` to direction `b`.
        static func arc(_ a: Vec3, _ b: Vec3) -> Quat {
            let a = normalize(a), b = normalize(b)
            let d = dot(a, b)
            if d < -0.999999 {
                let side = abs(a.x) < 0.9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0)
                return Quat(axis: normalize(cross(a, side)), degrees: 180)
            }
            let v = cross(a, b), w = 1 + d
            let n = (dot(v, v) + w * w).squareRoot()
            return Quat(x: v.x / n, y: v.y / n, z: v.z / n, w: w / n)
        }

        /// The reading of `rotation` as Bend · Side · Twist that is inside `limits`, or nearest it (its
        /// `violation` is how many degrees it lies outside), and among equals the one nearest `near`.
        static func legalReading(_ rotation: Quat, _ limits: LimitBox, near: JointAngles) -> (angles: JointAngles, violation: Float) {
            best(of: JointAngles.readings(of: rotation, near: near), limits, near: near)
        }

        /// Of `readings` (each moved by whole turns into the box), the one inside `limits` or nearest it,
        /// and among equals the one nearest `near`.
        static func best(of readings: [JointAngles], _ limits: LimitBox, near: JointAngles) -> (angles: JointAngles, violation: Float) {
            var best: (angles: JointAngles, violation: Float, distance: Float)?
            for reading in readings {
                var angles = JointAngles(), violation: Float = 0, distance: Float = 0
                for (axis, limit) in [(\JointAngles.bend, limits.bend), (\JointAngles.side, limits.side), (\JointAngles.twist, limits.twist)] {
                    let (value, outside) = fit(reading[keyPath: axis], limit, near: near[keyPath: axis])
                    angles[keyPath: axis] = value
                    violation += outside
                    distance += abs(value - near[keyPath: axis])
                }
                if best == nil || violation < best!.violation - 1e-4
                    || (abs(violation - best!.violation) <= 1e-4 && distance < best!.distance) {
                    best = (angles, violation, distance)
                }
            }
            return (best!.angles, best!.violation)
        }

        /// `angle` moved by whole turns into `limit` (for a free axis, next to `near`), with how far
        /// outside it still is.
        private static func fit(_ angle: Float, _ limit: AxisLimit, near: Float) -> (Float, Float) {
            switch limit {
            case .free:
                return (angle + 360 * ((near - angle) / 360).rounded(), 0)
            case .range(let lower, let upper):
                let tolerance: Float = 1e-3
                var best: (value: Float, outside: Float) = (angle, .infinity)
                for turns in -2...2 {
                    let a = angle + 360 * Float(turns)
                    let outside: Float = a < lower - tolerance ? lower - a : (a > upper + tolerance ? a - upper : 0)
                    if outside < best.outside { best = (outside == 0 ? min(max(a, lower), upper) : a, outside) }
                }
                return best
            }
        }
    }
}

nonisolated extension Engine3D.JointAngles {
    /// The two ways to read `q` as `Bend · Side · Twist` (`rotation`'s order), in degrees: Side within
    /// ±90° and its mirror past 90°. Bend is read first; Side and Twist are then read from what is left
    /// once that Bend is undone, so near Side ±90° — where Bend and Twist turn about one axis — an
    /// uncertain Bend is taken up by Twist and the reading stays exact. At the gimbal itself Bend keeps
    /// `near`'s value.
    static func readings(of q: Engine3D.Quat, near: Engine3D.JointAngles = .zero) -> [Engine3D.JointAngles] {
        let y = q.rotate(Engine3D.Vec3(0, 1, 0))
        let degrees: (Float) -> Float = { $0 * 180 / .pi }
        let bend = abs(y.y) + abs(y.z) > 1e-6 ? degrees(atan2(y.z, y.y)) : near.bend
        return [bend, bend + 180].map { bend in
            // What is left is Rz(side) · Ry(twist): its +Y is (−sin side, cos side, 0), its +X has no Y part
            // and its third row is (−sin twist, 0, cos twist).
            let rest = Engine3D.Quat(axis: Engine3D.Vec3(1, 0, 0), degrees: -bend) * q
            let ry = rest.rotate(Engine3D.Vec3(0, 1, 0)), rx = rest.rotate(Engine3D.Vec3(1, 0, 0))
            let rz = rest.rotate(Engine3D.Vec3(0, 0, 1))
            return Engine3D.JointAngles(bend: bend, side: degrees(atan2(-ry.x, ry.y)), twist: degrees(atan2(-rx.z, rz.z)))
        }
    }
}
