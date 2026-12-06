import XCTest

/// FIGURE_3D.md H1: the hand (`Engine3D/Content/Hand`) — 16 joints with roles and limits, one rigid mesh,
/// the five presets and the curl sliders (owner, Q7), the same hand on the figure and on its own, FK and
/// limits as E1 and E3 have them, and each preset drawn by the CPU renderer.
final class HandLogicTests: XCTestCase {
    typealias E = Engine3D

    /// The man's hand: the figure's own numbers, so the standalone hand matches the figure's.
    private let size = Mannequin.Body.man.proportions.hand

    /// Each joint's frame at rest pose `angles` (by name), by name.
    private func posed(_ skeleton: E.Skeleton, _ angles: [String: E.JointAngles]) -> [String: E.Mat4] {
        let model = skeleton.forwardKinematics(skeleton.joints.map { angles[$0.name] ?? .zero })
        return Dictionary(uniqueKeysWithValues: zip(skeleton.joints.map(\.name), model))
    }

    /// A finger's tip — its distal bone's end — and knuckle, for a hand in `shape`.
    private func tipAndKnuckle(_ finger: Hand.Finger, _ side: Hand.Side, _ shape: Hand.Shape, size: Hand.Dimensions? = nil) -> (tip: E.Vec3, knuckle: E.Vec3) {
        let size = size ?? self.size
        let skeleton = Hand.skeleton(size, side)
        let model = posed(skeleton, shape.angles(side))
        let distal = Hand.joint(finger, 3, side)
        let spec = Hand.layout(size, side, wrist: .zero, parent: nil).first { $0.name == distal }!
        let length = E.length(spec.end - spec.frame.transformPoint(.zero))
        return (model[distal]!.transformPoint(E.Vec3(0, length, 0)), model[Hand.joint(finger, 1, side)]!.transformPoint(.zero))
    }

    /// How open a finger is: its tip's distance from its knuckle over the finger's straight length.
    private func openness(_ finger: Hand.Finger, _ side: Hand.Side, _ shape: Hand.Shape) -> Float {
        let open = tipAndKnuckle(finger, side, Hand.Shape(thumb: 0, index: 0, middle: 0, ring: 0, little: 0, spread: 0))
        let now = tipAndKnuckle(finger, side, shape)
        return E.length(now.tip - now.knuckle) / E.length(open.tip - open.knuckle)
    }

    // MARK: Joints

    /// The H1 gate: 16 joints — the wrist, then three a finger — each with its own role, the wrist the
    /// root; and the skeleton validates.
    func testTheHandHasSixteenJointsEachWithItsRole() throws {
        for side in Hand.Side.allCases {
            let skeleton = Hand.skeleton(size, side)
            try skeleton.validate()
            XCTAssertEqual(skeleton.joints.count, 16)
            XCTAssertNil(skeleton.joints[0].parent)
            XCTAssertEqual(skeleton.joints[0].role, side == .left ? .handL : .handR)
            let roles = skeleton.joints.compactMap(\.role)
            XCTAssertEqual(roles.count, 16)
            XCTAssertEqual(Set(roles).count, 16)
            let fingerRoles = E.JointRole.allCases.filter { role in
                role.rawValue.hasSuffix(side.rawValue) && ["Proximal", "Intermediate", "Distal"].contains { role.rawValue.contains($0) }
            }
            XCTAssertEqual(Set(roles.dropFirst()), Set(fingerRoles), "\(side)")
            XCTAssertEqual(fingerRoles.count, 15)
            for (i, joint) in skeleton.joints.enumerated().dropFirst() {
                XCTAssertNotEqual(joint.limits.bend, .free, "\(joint.name) has a box")
                XCTAssertLessThan(try XCTUnwrap(joint.parent), i)
            }
        }
    }

    /// The figure holds this hand: its wrist and finger joints have the standalone hand's names, roles,
    /// limits and rests, and its mesh's hand vertices are the standalone mesh moved to the figure's wrist —
    /// for the smooth parts and the blocks.
    func testTheFigureHoldsTheSameHand() throws {
        let body = Mannequin.Body.woman, size = body.proportions.hand
        let figure = Mannequin.skeleton(body)
        let rest = figure.forwardKinematics(Array(repeating: .zero, count: figure.joints.count))
        for side in Hand.Side.allCases {
            let hand = Hand.skeleton(size, side)
            var indices = [Int]()
            for (k, joint) in hand.joints.enumerated() {
                let i = try XCTUnwrap(figure.index(named: joint.name), joint.name)
                indices.append(i)
                XCTAssertEqual(figure.joints[i].role, joint.role)
                XCTAssertEqual(figure.joints[i].limits, joint.limits)
                if k > 0 {
                    assertNear(figure.joints[i].rest.translation, joint.rest.translation, accuracy: 1e-5, joint.name)
                    XCTAssertEqual(figure.joints[i].parent.map { figure.joints[$0].name }, joint.parent.map { hand.joints[$0].name })
                }
            }
            XCTAssertEqual(figure.joints[indices[0]].parent, figure.index(named: Mannequin.J.elbow(side)), "the wrist hangs from the elbow")
            let wrist = rest[indices[0]].transformPoint(.zero)
            for (look, blocky) in [(Mannequin.Look.wooden, false), (.blocks, true)] {
                let mesh = Mannequin.mesh(body, look), alone = Hand.mesh(size, side, blocky: blocky)
                guard case .rigid(let joints) = mesh.skin, case .rigid(let aloneJoints) = alone.skin else { return XCTFail("rigid") }
                // The figure's hand is its last parts on those joints; before them sits only the body's
                // wrist ball, on the wrist.
                let own = Set(indices.map { UInt16($0) })
                let onHand = zip(mesh.positions, joints).filter { own.contains($0.1) }
                XCTAssertGreaterThanOrEqual(onHand.count, alone.positions.count, "\(side) \(look)")
                let ball = onHand.dropLast(alone.positions.count), parts = onHand.suffix(alone.positions.count)
                XCTAssertTrue(ball.allSatisfy { $0.1 == UInt16(indices[0]) }, "\(side) \(look): only the wrist ball before the hand")
                for (a, b) in zip(parts.map(\.0), alone.positions) { assertNear(a, b + wrist, accuracy: 1e-5, "\(side) \(look)") }
                XCTAssertEqual(parts.map { hand.index(named: figure.joints[Int($0.1)].name)! }, aloneJoints.map(Int.init),
                               "each vertex on the same joint")
            }
        }
    }

    // MARK: Proportions

    /// Each joint's bone, from its origin to its end, for a hand in `shape`.
    private func bones(_ d: Hand.Dimensions, _ side: Hand.Side, _ shape: Hand.Shape) -> [String: (E.Vec3, E.Vec3)] {
        let skeleton = Hand.skeleton(d, side)
        let model = posed(skeleton, shape.angles(side))
        var bones = [String: (E.Vec3, E.Vec3)]()
        for spec in Hand.layout(d, side, wrist: .zero, parent: nil) {
            let length = E.length(spec.end - spec.frame.transformPoint(.zero))
            bones[spec.name] = (model[spec.name]!.transformPoint(.zero), model[spec.name]!.transformPoint(E.Vec3(0, length, 0)))
        }
        return bones
    }

    private func distance(_ p: E.Vec3, _ bone: (E.Vec3, E.Vec3)) -> Float {
        let ab = bone.1 - bone.0
        let t = max(0, min(1, E.dot(p - bone.0, ab) / E.dot(ab, ab)))
        return E.length(p - (bone.0 + t * ab))
    }

    /// A Loomis hand on every body: the middle finger about as long as the palm; the thumb rooted low on
    /// the palm's thumb side by the wrist, turned 25–45° palmward off the palm's plane, and long enough to
    /// lay its tip at the index finger's knuckle.
    func testEveryBodyHasALoomisHand() {
        for body in Mannequin.Body.allCases {
            let d = body.proportions.hand, h = d.unit
            for side in Hand.Side.allCases {
                let rest = bones(d, side, Hand.Shape(thumb: 0, index: 0, middle: 0, ring: 0, little: 0, spread: 0))
                let middle = (1...3).map { k in rest[Hand.joint(.middle, k, side)]! }.map { E.length($0.1 - $0.0) }.reduce(0, +)
                XCTAssertTrue((0.95...1.1).contains(middle / (d.palm * h)), "\(body) \(side): middle finger / palm \(middle / (d.palm * h))")
                let root = rest[Hand.joint(.thumb, 1, side)]!.0
                XCTAssertLessThan(-root.y, 0.15 * d.palm * h, "\(body) \(side): the thumb roots by the wrist")
                XCTAssertGreaterThan(root.z, 0, "\(body) \(side): on the thumb side")
                XCTAssertGreaterThan(-side.sign * root.x, 0, "\(body) \(side): in front of the palm")
                let direction = E.normalize(rest[Hand.joint(.thumb, 1, side)]!.1 - root)
                let offPlane = asin(-side.sign * direction.x) * 180 / .pi
                XCTAssertTrue((25...45).contains(offPlane), "\(body) \(side): the thumb \(offPlane)° off the palm's plane")
                let thumb = (1...3).map { k in rest[Hand.joint(.thumb, k, side)]! }.map { E.length($0.1 - $0.0) }.reduce(0, +)
                let knuckle = -rest[Hand.joint(.index, 1, side)]!.0.y
                XCTAssertTrue((0.95...1.15).contains((-root.y + thumb) / knuckle), "\(body) \(side): laid along the palm the thumb reaches \((-root.y + thumb) / knuckle) of the index knuckle")
            }
        }
    }

    /// A fist and a point close the thumb over the curled fingers' middle segments, its pad and tip
    /// touching them (the two radii, 1.15 + 0.92 finger radii, apart); a grip holds it just beside the
    /// index finger. The thumb never passes through the palm or a finger.
    func testTheThumbClosesOverTheFingers() {
        let h = size.unit, radius = size.fingerRadius * h
        let cases: [(Hand.Preset, [Hand.Finger], [Int], ClosedRange<Float>)] = [
            (.fist, [.index, .middle], [2], 1.8...2.6), (.point, [.middle], [2], 1.8...2.6), (.grip, [.index], [2, 3], 2...3.2)]
        for side in Hand.Side.allCases {
            for (preset, fingers, segments, touching) in cases {
                let bone = bones(size, side, Hand.Shape(preset))
                let distal = bone[Hand.joint(.thumb, 3, side)]!
                let targets = fingers.flatMap { f in segments.map { bone[Hand.joint(f, $0, side)]! } }
                for (name, point) in [("pad", distal.0 + 0.6 * (distal.1 - distal.0)), ("tip", distal.1)] {
                    let gap = targets.map { distance(point, $0) }.min()!
                    XCTAssertTrue(touching.contains(gap / radius), "\(preset) \(side): the thumb's \(name) \(gap / radius) finger radii from the fingers")
                }
                for k in 2...3 {
                    let (a, b) = bone[Hand.joint(.thumb, k, side)]!
                    for t in stride(from: Float(0), through: 1, by: 0.25) {
                        let p = a + t * (b - a)
                        let inPalm = abs(p.x) < size.palmThickness * h / 2 + radius && p.y < -0.02 * h && p.y > -size.palm * h
                            && abs(p.z) < size.palmWidth * h / 2
                        XCTAssertFalse(inPalm, "\(preset) \(side): the thumb passes through the palm")
                        for finger in Hand.Finger.allCases where finger != .thumb {
                            for j in 1...3 {
                                XCTAssertGreaterThan(distance(p, bone[Hand.joint(finger, j, side)]!), 1.5 * radius,
                                                     "\(preset) \(side): the thumb passes through \(finger)")
                            }
                        }
                    }
                }
            }
        }
    }

    /// Open and relaxed, the thumb splays out from the palm's side: seen straight at the palm it stands
    /// 40–60° off the index finger, its tip well clear of the index, so the web between them shows.
    func testAnOpenHandSplaysItsThumb() {
        let radius = size.fingerRadius * size.unit
        for side in Hand.Side.allCases {
            for preset in [Hand.Preset.open, .relaxed] {
                let bone = bones(size, side, Hand.Shape(preset))
                let root = bone[Hand.joint(.thumb, 1, side)]!.0, tip = bone[Hand.joint(.thumb, 3, side)]!.1
                let knuckle = bone[Hand.joint(.index, 1, side)]!.0, indexTip = bone[Hand.joint(.index, 3, side)]!.1
                // Straight at the palm: drop the palm-normal (x) part.
                let thumb = E.normalize(E.Vec3(0, tip.y - root.y, tip.z - root.z))
                let index = E.normalize(E.Vec3(0, indexTip.y - knuckle.y, indexTip.z - knuckle.z))
                let splay = acos(min(max(E.dot(thumb, index), -1), 1)) * 180 / .pi
                XCTAssertTrue((40...60).contains(splay), "\(preset) \(side): the thumb \(splay)° off the index")
                let gap = (1...3).map { distance(tip, bone[Hand.joint(.index, $0, side)]!) }.min()! / radius
                XCTAssertGreaterThan(gap, 6, "\(preset) \(side): the thumb's tip clear of the index (web)")
            }
        }
    }

    // MARK: Presets

    /// Every preset, and both ends of every curl slider, names the hand's joints and sits inside every
    /// limit box on both sides: §2 ruling 10's in-betweens stay legal only if the keys are.
    func testEveryPresetStaysInsideItsLimits() {
        var shapes = Hand.Preset.allCases.map { ("\($0)", Hand.Shape($0)) }
        for c: Float in [0, 1] { shapes.append(("curl \(c)", Hand.Shape(thumb: c, index: c, middle: c, ring: c, little: c, spread: c))) }
        for side in Hand.Side.allCases {
            let skeleton = Hand.skeleton(size, side)
            for (name, shape) in shapes {
                let angles = shape.angles(side)
                XCTAssertEqual(angles.count, 15, name)
                for (joint, a) in angles {
                    guard let i = skeleton.index(named: joint) else { XCTFail("\(name) names no joint \(joint)"); continue }
                    XCTAssertEqual(skeleton.joints[i].limits.clamp(a), a, "\(name) \(side): \(joint)")
                }
                // A finger's last joint bends two-thirds of its middle one (§8).
                for finger in Hand.Finger.allCases where finger != .thumb {
                    let middle = angles[Hand.joint(finger, 2, side)]!.bend, last = angles[Hand.joint(finger, 3, side)]!.bend
                    XCTAssertEqual(last, middle * 2 / 3, accuracy: 1e-4, "\(name) \(side): \(finger)")
                }
            }
            // A slider past its ends is its end.
            let over = Hand.Shape(thumb: 1.6, index: 1.6, middle: 1.6, ring: 1.6, little: 1.6, spread: 0)
            let under = Hand.Shape(thumb: -0.4, index: -0.4, middle: -0.4, ring: -0.4, little: -0.4, spread: 0)
            XCTAssertEqual(over.angles(side), Hand.Shape(thumb: 1, index: 1, middle: 1, ring: 1, little: 1, spread: 0).angles(side))
            XCTAssertEqual(under.angles(side), Hand.Shape(thumb: 0, index: 0, middle: 0, ring: 0, little: 0, spread: 0).angles(side))
        }
    }

    /// The curl slider closes a finger toward the palm: as it moves up, the tip comes in nearer the
    /// knuckle each step, always on the palm side (−X for the left hand, whose palm faces the body). Fully
    /// curled, a finger is a fist's: its tip back up by the knuckle, inside the palm. On a child's hand.
    func testCurlClosesAFingerTowardThePalm() {
        let child = Mannequin.Body.child.proportions.hand
        for finger in Hand.Finger.allCases where finger != .thumb {
            var last = Float.infinity
            for c: Float in [0, 0.25, 0.5, 0.75, 1] {
                var shape = Hand.Shape(.open)
                shape.curl[finger] = c
                let (tip, base) = tipAndKnuckle(finger, .left, shape, size: child)
                let reach = E.length(tip - base)
                XCTAssertLessThan(reach, last - 0.002, "\(finger) at \(c) closes")
                if c > 0 { XCTAssertLessThan(tip.x, base.x - 0.003, "\(finger) at \(c) is palmward") }
                last = reach
            }
            XCTAssertLessThan(last, 0.45 * child.finger * child.unit, "\(finger): a fist's tip is by the knuckle")
        }
    }

    /// Each preset is the shape its name says, read from where the fingertips land: open has every finger
    /// straight; a fist has all four curled in; point has the index straight and the rest curled; grip
    /// has them half closed round a handle; relaxed curls more toward the little finger. On both hands.
    func testEachPresetIsTheShapeItsNameSays() {
        let four: [Hand.Finger] = [.index, .middle, .ring, .little]
        for side in Hand.Side.allCases {
            func open(_ preset: Hand.Preset, _ finger: Hand.Finger) -> Float { openness(finger, side, Hand.Shape(preset)) }
            for finger in four {
                XCTAssertGreaterThan(open(.open, finger), 0.99, "open \(finger)")
                XCTAssertLessThan(open(.fist, finger), 0.45, "fist \(finger)")
                XCTAssertTrue((0.45...0.9).contains(open(.grip, finger)), "grip \(finger): \(open(.grip, finger))")
                XCTAssertEqual(open(.point, finger) > 0.99, finger == .index, "point \(finger)")
            }
            XCTAssertGreaterThan(open(.relaxed, .index), open(.relaxed, .little) + 0.05, "relaxed curls toward the little finger")
            XCTAssertLessThan(open(.fist, .thumb), open(.open, .thumb) - 0.1, "a fist closes the thumb")
            // The open hand spreads: its index and little tips are farther apart than a fist's knuckles.
            let spread = E.length(tipAndKnuckle(.index, side, Hand.Shape(.open)).tip - tipAndKnuckle(.little, side, Hand.Shape(.open)).tip)
            let straight = E.length(tipAndKnuckle(.index, side, Hand.Shape(.fist)).knuckle - tipAndKnuckle(.little, side, Hand.Shape(.fist)).knuckle)
            XCTAssertGreaterThan(spread, 1.3 * straight, "the open hand fans out")
        }
    }

    // MARK: FK and limits, as in E1 and E3

    /// FK as E1 has it, worked by hand: bending the left index's knuckle 90° swings its middle joint from
    /// straight down to a proximal bone's length toward the palm (−X); the sliders clamp; the rig poses a
    /// finger by FABRIK within its boxes.
    func testFKAndLimitsOnTheHand() throws {
        let skeleton = Hand.skeleton(size, .left)
        let knuckle = Hand.joint(.index, 1, .left), middle = Hand.joint(.index, 2, .left)
        let straight = posed(skeleton, [:]), bent = posed(skeleton, [knuckle: E.JointAngles(bend: 90)])
        let base = straight[knuckle]!.transformPoint(.zero)
        let proximal = E.length(straight[middle]!.transformPoint(.zero) - base)
        XCTAssertEqual(proximal, Hand.Finger.segments[0] * size.finger * Hand.Finger.index.layout.length * size.unit, accuracy: 1e-6)
        assertNear(bent[middle]!.transformPoint(.zero), base + E.Vec3(-proximal, 0, 0), accuracy: 1e-5, "bent toward the palm")

        let rig = E.Rig(skeleton)
        let i = try XCTUnwrap(skeleton.index(named: knuckle))
        let pose = Array(repeating: E.JointAngles.zero, count: 16)
        XCTAssertEqual(rig.setting(i, to: E.JointAngles(bend: 200, side: 50, twist: 30), in: pose)[i], E.JointAngles(bend: 90, side: 20, twist: 0))

        let distal = try XCTUnwrap(skeleton.index(named: Hand.joint(.index, 3, .left)))
        let chain = try XCTUnwrap(rig.chain(from: i, to: distal))
        var generator = Engine3DFixtures.Seeded(seed: 11)
        for _ in 0..<50 {
            var goal = pose
            for j in [i, i + 1] {
                guard case .range(let lower, let upper) = skeleton.joints[j].limits.bend else { return XCTFail() }
                goal[j].bend = .random(in: lower...upper, using: &generator)
            }
            let target = rig.effector(chain, goal)
            let solved = rig.solve(chain, to: target, from: pose)
            XCTAssertLessThan(E.length(rig.effector(chain, solved) - target), 1e-3)
            for (joint, a) in zip(skeleton.joints, solved) { XCTAssertEqual(joint.limits.clamp(a), a, joint.name) }
        }
    }

    // MARK: Mesh

    /// A hand alone is one rigid mesh with parts on all 16 joints. Its bytes are a pure function of size,
    /// side, shape and `Hand.geometryVersion` — they repeat and match the pins — and its id moves with
    /// each of them.
    func testTheMeshIsRigidOnTheHandAndPinned() throws {
        XCTAssertEqual(Hand.geometryVersion, 2, "re-pin the hashes below for the new version")
        let pins = ["L.smooth": "039f8fac7f6f3d96baaa8594f1239ae2", "R.smooth": "2695bb1203adeadb88a9522e70b07e18",
                    "L.blocks": "bf4fd9ad5142a81f9ab7254f449e53d6", "R.blocks": "1c14c5d50fda5e6139283af11193adc2"]
        var ids = Set<String>()
        for side in Hand.Side.allCases {
            for blocky in [false, true] {
                let mesh = Hand.mesh(size, side, blocky: blocky)
                try mesh.validate()
                guard case .rigid(let joints) = mesh.skin else { return XCTFail("rigid") }
                XCTAssertEqual(Set(joints), Set(0..<16), "a part on every joint")
                let key = "\(side.rawValue).\(blocky ? "blocks" : "smooth")"
                XCTAssertEqual(hash(mesh), hash(Hand.mesh(size, side, blocky: blocky)), "\(key) repeats")
                XCTAssertEqual(hash(mesh), pins[key], "\(key): bump Hand.geometryVersion and re-pin")
                ids.insert(Hand.meshID(size, side, blocky: blocky).rawValue)
            }
        }
        ids.insert(Hand.meshID(Mannequin.Body.child.proportions.hand, .left, blocky: false).rawValue)
        var scaled = size
        scaled.unit *= 1.1
        ids.insert(Hand.meshID(scaled, .left, blocky: false).rawValue)
        XCTAssertEqual(ids.count, 6, "side, shape, size and scale each name a different mesh")
        XCTAssertTrue(Hand.meshID(size, .left, blocky: false).rawValue.hasSuffix(".g2"))
    }

    private func hash(_ mesh: E.Mesh) -> String {
        var h = E.StableHasher()
        mesh.positions.forEach { h.combine($0) }
        mesh.normals.forEach { h.combine($0) }
        mesh.indices.forEach { h.combine(UInt64($0)) }
        if case .rigid(let joints) = mesh.skin { joints.forEach { h.combine(UInt64($0)) } }
        return String(format: "%016llx%016llx", h.high, h.low)
    }

    // MARK: Drawn

    /// The presets are drawn, not only stored: a left hand on its own in a 3D layer, seen from its palm
    /// side through the CPU renderer — the open hand covers far more of the picture than the fist, and
    /// pointing lies between, its finger reaching below the fist.
    func testEachPresetIsDrawn() throws {
        let canvas = E.CanvasSize(width: 240, height: 240)
        func covered(_ preset: Hand.Preset) throws -> (pixels: Int, lowest: Int) {
            let material = E.Material(shading: .flat, base: E.RGB(r: 0.5, g: 0.5, b: 0.5))
            let scene = E.Scene(nodes: [
                E.Node(id: E.NodeID("cam"), camera: E.Camera(pivot: E.Vec3(0, -0.11, 0), yaw: -90, distance: 0.7, lens: 50)),
                E.Node(id: E.NodeID("amb"), light: .ambient(E.Light.Ambient(strength: 1))),
                Hand.node(E.NodeID("hand1"), size, .left, shape: Hand.Shape(preset), material: material),
            ], camera: E.NodeID("cam"))
            let render = try E.RenderScene(posed: scene.posed(atFrame: 0, channels: E.ChannelValues()), canvas: canvas,
                                           meshes: [Hand.meshID(size, .left, blocky: false): Hand.mesh(size, .left, blocky: false)])
            let image = try E.CPURenderer().render(render, window: .whole(canvas), pixelsPerPoint: 1, cancel: { false })
            var pixels = 0, bottom = 0
            for y in 0..<image.height { for x in 0..<image.width where image.bytes[(y * image.width + x) * 4 + 3] > 0 { pixels += 1; bottom = max(bottom, y) } }
            return (pixels, bottom)
        }
        let open = try covered(.open), fist = try covered(.fist), point = try covered(.point)
        XCTAssertGreaterThan(fist.pixels, 500, "the fist is drawn")
        XCTAssertGreaterThan(open.pixels, fist.pixels * 3 / 2, "the open hand covers more")
        XCTAssertTrue((fist.pixels..<open.pixels).contains(point.pixels), "pointing lies between")
        // The hand hangs down the picture: the pointing finger reaches lower than the fist.
        XCTAssertGreaterThan(point.lowest, fist.lowest + 10, "the index reaches past the fist")
    }
}
