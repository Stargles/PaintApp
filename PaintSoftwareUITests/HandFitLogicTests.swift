import XCTest

/// FIGURE_3D.md H2: `HandFit` — 21 points from a hand-pose recognizer to a hand's turn, place and finger
/// angles. Every photo here is synthetic: a legal pose of `Hand.skeleton`, posed by the engine's own
/// forward kinematics, put in front of a pinhole camera and projected, with noise where stated.
final class HandFitLogicTests: XCTestCase {
    typealias E = Engine3D

    private let size = Mannequin.Body.man.proportions.hand
    /// A 3:4 portrait photo, its focal length one image height.
    private let aspect: Float = 0.75

    /// A hand in front of the camera: which hand, its finger angles (one a joint), its turn and its wrist.
    private struct Truth {
        var side: Hand.Side
        var angles: [E.JointAngles]
        var rotation: E.Quat
        var position: E.Vec3
    }

    /// The 21 points of `truth` in the hand's space: the wrist, then each finger's three joints and tip,
    /// by the engine's FK and the layout's bone ends.
    private func points(_ truth: Truth) -> [E.Vec3] {
        let skeleton = Hand.skeleton(size, truth.side), layout = Hand.layout(size, truth.side, wrist: .zero, parent: nil)
        let model = skeleton.forwardKinematics(truth.angles)
        var points = [model[0].transformPoint(.zero)]
        for finger in Hand.Finger.allCases {
            for k in 1...3 { points.append(model[skeleton.index(named: Hand.joint(finger, k, truth.side))!].transformPoint(.zero)) }
            let distal = skeleton.index(named: Hand.joint(finger, 3, truth.side))!
            let length = E.length(layout[distal].end - layout[distal].frame.transformPoint(.zero))
            points.append(model[distal].transformPoint(E.Vec3(0, length, 0)))
        }
        return points
    }

    /// The photo of `truth`: each point through the pinhole, in normalised coordinates (y up), with
    /// Gaussian noise of `sigma` image heights.
    private func photo(_ truth: Truth, sigma: Float = 0, confidence: Float = 0.9, chirality: Hand.Side?? = .none,
                       rng: inout Engine3DFixtures.Seeded) -> HandObservation {
        let projected = points(truth).map { p -> E.Vec2 in
            let c = truth.rotation.rotate(p) + truth.position
            let u = E.Vec2(c.x, c.y) / -c.z
            return E.Vec2((u.x + sigma * gaussian(&rng)) / aspect + 0.5, u.y + sigma * gaussian(&rng) + 0.5)
        }
        return HandObservation(points: projected, confidence: Array(repeating: confidence, count: 21),
                               chirality: chirality ?? truth.side, imageAspect: aspect, focalLength: 1)
    }

    /// The truth's own miss against the photo: the RMS distance from each photographed point to the true
    /// joint, in the photo's palm lengths — what noise alone costs.
    private func truthError(_ truth: Truth, _ photo: HandObservation) -> Float {
        let image = photo.points.map { E.Vec2(($0.x - 0.5) * aspect, $0.y - 0.5) }
        let truePoints = points(truth).map { p -> E.Vec2 in
            let c = truth.rotation.rotate(p) + truth.position
            return E.Vec2(c.x, c.y) / -c.z
        }
        let palm = truePoints[HandFit.landmark(.middle, 0)] - truePoints[0]
        let squares = zip(image, truePoints).map { (($0 - $1) * ($0 - $1)).sum() }.reduce(0, +)
        return (squares / 21).squareRoot() / (palm * palm).sum().squareRoot()
    }

    private func gaussian(_ rng: inout Engine3DFixtures.Seeded) -> Float {
        let u1 = Float.random(in: 1e-7..<1, using: &rng), u2 = Float.random(in: 0..<1, using: &rng)
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }

    /// A legal pose: every finger angle uniform in its box, the DIP within 10° of ⅔ of the PIP as real
    /// fingers are (§8); the wrist at zero.
    private func randomAngles(_ side: Hand.Side, _ rng: inout Engine3DFixtures.Seeded) -> [E.JointAngles] {
        let skeleton = Hand.skeleton(size, side)
        func value(_ limit: E.AxisLimit) -> Float {
            guard case .range(let lower, let upper) = limit, lower < upper else { return 0 }
            return Float.random(in: lower...upper, using: &rng)
        }
        var angles = skeleton.joints.enumerated().map { i, joint in
            i == 0 ? E.JointAngles.zero : E.JointAngles(bend: value(joint.limits.bend), side: value(joint.limits.side))
        }
        for finger in Hand.Finger.allCases where finger != .thumb {
            let pip = skeleton.index(named: Hand.joint(finger, 2, side))!, dip = skeleton.index(named: Hand.joint(finger, 3, side))!
            angles[dip].bend = skeleton.joints[dip].limits.bend.clamp(angles[pip].bend * 2 / 3 + Float.random(in: -10...10, using: &rng))
        }
        return angles
    }

    /// A uniformly random turn.
    private func randomRotation(_ rng: inout Engine3DFixtures.Seeded) -> E.Quat {
        let v = E.Vec4(gaussian(&rng), gaussian(&rng), gaussian(&rng), gaussian(&rng))
        let n = (v * v).sum().squareRoot()
        return E.Quat(x: v.x / n, y: v.y / n, z: v.z / n, w: v.w / n)
    }

    /// The hand's middle knuckle 45 cm in front of the camera, a little off centre.
    private func truth(_ side: Hand.Side, _ angles: [E.JointAngles], _ rotation: E.Quat, offset: E.Vec2 = .zero) -> Truth {
        var t = Truth(side: side, angles: angles, rotation: rotation, position: .zero)
        let knuckle = points(t)[HandFit.landmark(.middle, 0)]
        t.position = E.Vec3(offset.x, offset.y, -0.45) - rotation.rotate(knuckle)
        return t
    }

    /// The angle between two turns, in degrees.
    private func degrees(_ a: E.Quat, _ b: E.Quat) -> Float {
        let d = abs(a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w)
        return 2 * acos(min(d, 1)) * 180 / .pi
    }

    /// Each finger joint's miss, in degrees: the angle between the true and the fitted joint turn.
    private func jointErrors(_ truth: Truth, _ fit: HandFit.Result) -> [Float] {
        (1..<16).map { degrees(truth.angles[$0].rotation, fit.angles[$0].rotation) }
    }

    /// A grip, the hand turned so the camera sees it from the thumb side and a little below.
    private func gripTruth(_ side: Hand.Side) -> Truth {
        let skeleton = Hand.skeleton(size, side), named = Hand.Shape(.grip).angles(side)
        return truth(side, skeleton.joints.map { named[$0.name] ?? .zero },
                     E.Quat(axis: E.Vec3(0, 1, 0), degrees: 35) * E.Quat(axis: E.Vec3(1, 0, 0), degrees: -20)
                        * E.Quat(axis: E.Vec3(0, 0, 1), degrees: 160))
    }

    // MARK: The model

    /// The fit's chains are the engine's skeleton: for random poses on both sides its 21 points equal the
    /// skeleton's FK.
    func testTheFitsPointsAreTheSkeletonsJoints() {
        var rng = Engine3DFixtures.Seeded(seed: 3)
        for side in Hand.Side.allCases {
            let model = HandFit.Model(size, side)
            for _ in 0..<5 {
                let angles = randomAngles(side, &rng)
                let expected = points(Truth(side: side, angles: angles, rotation: .identity, position: .zero))
                assertNear(model.wristPoint, expected[0], accuracy: 1e-6)
                for finger in Hand.Finger.allCases {
                    let joints = model.joints[finger.ordinal]
                    let fitted = model.points(finger, joints.map { angles[$0] })
                    for k in 0..<4 { assertNear(fitted[k], expected[HandFit.landmark(finger, k)], accuracy: 1e-5, "\(finger) \(k)") }
                    assertNear(model.knuckles[finger.ordinal], expected[HandFit.landmark(finger, 0)], accuracy: 1e-6)
                }
            }
        }
    }

    // MARK: The round trip

    /// A noiseless photo of a grip is fitted exactly: every joint within 1°, the turn within 1°, the wrist
    /// within 2 mm, and the points met.
    func testANoiselessPhotoIsFittedExactly() throws {
        var rng = Engine3DFixtures.Seeded(seed: 1)
        for side in Hand.Side.allCases {
            let truth = gripTruth(side)
            let fit = try XCTUnwrap(HandFit.fit(photo(truth, rng: &rng), size: size))
            XCTAssertEqual(fit.side, side)
            XCTAssertLessThan(jointErrors(truth, fit).max()!, 1, "\(side)")
            XCTAssertLessThan(degrees(fit.rotation, truth.rotation), 1)
            XCTAssertLessThan(E.length(fit.position - truth.position), 0.002)
            XCTAssertLessThan(fit.error, 1e-3)
            XCTAssertEqual(fit.angles[0], .zero, "the turn holds the wrist")
            XCTAssertTrue(fit.relaxed.isEmpty)
        }
    }

    /// The H2 gate: 200 random legal hands, each turned at random (any view at all) with its middle
    /// knuckle 45 cm away, photographed with noise of 0.001 image heights (about ½ % of the palm). 21
    /// points in 2D do not decide every joint — a bone seen end-on or a finger flexed in a plane the camera
    /// sees edge-on fits two ways — so the bar is in three parts:
    /// - **the fit never loses to the truth**: no fit misses the photo's points by more than the true pose
    ///   does (2 % slack) — the solver finds the best explanation of the points;
    /// - **the joints**: half within 2° and 95 % within 8°;
    /// - **the palm**: its turn within 4° on 95 % of hands, and the hand's side as given.
    func testTwoHundredRandomHandsRoundTrip() throws {
        var rng = Engine3DFixtures.Seeded(seed: 7)
        var errors = [Float](), worst = [Float](), turns = [Float](), lost = 0
        let hands = OracleSweep.count(release: 200, debug: 40)
        for _ in 0..<hands {
            let side: Hand.Side = Bool.random(using: &rng) ? .left : .right
            let t = truth(side, randomAngles(side, &rng), randomRotation(&rng),
                          offset: E.Vec2(Float.random(in: -0.08...0.08, using: &rng), Float.random(in: -0.08...0.08, using: &rng)))
            let picture = photo(t, sigma: 0.001, rng: &rng)
            let fit = try XCTUnwrap(HandFit.fit(picture, size: size))
            XCTAssertEqual(fit.side, side)
            if fit.error > truthError(t, picture) * 1.02 + 1e-5 { lost += 1 }
            let e = jointErrors(t, fit)
            errors += e
            worst.append(e.max()!)
            turns.append(degrees(fit.rotation, t.rotation))
        }
        errors.sort(); worst.sort(); turns.sort()
        func at(_ a: [Float], _ p: Float) -> Float { a[min(a.count - 1, Int(Float(a.count) * p))] }
        print(String(format: "HandFit round trip: joints median %.2f°, p95 %.2f°, max %.1f°; per hand worst median %.1f°, " +
                     "%d of %d hands with a joint past 8°; palm turn p95 %.2f°, max %.1f°; fits that lost to the truth %d",
                     at(errors, 0.5), at(errors, 0.95), errors.last!, at(worst, 0.5), worst.filter { $0 > 8 }.count, hands,
                     at(turns, 0.95), turns.last!, lost))
        XCTAssertEqual(lost, 0, "a fit missed the points by more than the true pose does")
        XCTAssertLessThanOrEqual(at(errors, 0.5), 2)
        XCTAssertLessThanOrEqual(at(errors, 0.95), 8)
        XCTAssertLessThanOrEqual(at(turns, 0.95), 4)
    }

    // MARK: Chirality

    /// The palm's outward normal in the camera's space (the side a finger curls toward).
    private func palmNormal(_ side: Hand.Side, _ rotation: E.Quat) -> E.Vec3 {
        rotation.rotate(E.Vec3(-side.sign, 0, 0))
    }

    /// A left hand and the same photo mirrored are the left-palm-on / right-palm-away pair: the
    /// platform's chirality picks the mirror. Labelled left, the photo gives the left hand as posed;
    /// mirrored and labelled right, the right hand with the left's angles mirrored and its palm the
    /// mirror's way; labelled with the wrong hand, a hand whose palm faces the other way from the camera;
    /// unlabelled, the curled fingers decide.
    func testChiralityPicksTheMirror() throws {
        var rng = Engine3DFixtures.Seeded(seed: 5)
        let left = gripTruth(.left)
        let picture = photo(left, rng: &rng)
        var mirrored = picture
        mirrored.points = picture.points.map { E.Vec2(1 - $0.x, $0.y) }
        mirrored.chirality = .right

        let asLeft = try XCTUnwrap(HandFit.fit(picture, size: size))
        XCTAssertEqual(asLeft.side, .left)
        XCTAssertLessThan(jointErrors(left, asLeft).max()!, 1)
        let trueNormal = palmNormal(.left, left.rotation)
        XCTAssertGreaterThan(E.dot(palmNormal(.left, asLeft.rotation), trueNormal), cos(2 * Float.pi / 180))

        let asRight = try XCTUnwrap(HandFit.fit(mirrored, size: size))
        XCTAssertEqual(asRight.side, .right)
        for i in 1..<16 {
            let expected = Content3D.mirror(left.angles[i])
            XCTAssertEqual(asRight.angles[i].bend, expected.bend, accuracy: 1, "joint \(i)")
            XCTAssertEqual(asRight.angles[i].side, expected.side, accuracy: 1, "joint \(i)")
        }
        let mirroredNormal = E.Vec3(-trueNormal.x, trueNormal.y, trueNormal.z)
        XCTAssertGreaterThan(E.dot(palmNormal(.right, asRight.rotation), mirroredNormal), cos(2 * Float.pi / 180))

        var wrong = picture
        wrong.chirality = .right
        let asWrong = try XCTUnwrap(HandFit.fit(wrong, size: size))
        XCTAssertEqual(asWrong.side, .right)
        XCTAssertLessThan(palmNormal(.right, asWrong.rotation).z * trueNormal.z, 0, "the wrong hand faces the other way")
        XCTAssertGreaterThan(asWrong.error, 10 * asLeft.error + 1e-3, "the wrong hand does not fit as well")

        var unlabelled = picture
        unlabelled.chirality = nil
        XCTAssertEqual(try XCTUnwrap(HandFit.fit(unlabelled, size: size)).side, .left)
        mirrored.chirality = nil
        XCTAssertEqual(try XCTUnwrap(HandFit.fit(mirrored, size: size)).side, .right)
    }

    // MARK: Confidence

    /// A point below the floor is ignored — a fingertip, the thumb's MP, a knuckle — and its finger takes
    /// the relaxed preset; the other fingers are still fitted. Fewer than three confident palm points is no fit.
    func testLowConfidencePointsFallBackToRelaxed() throws {
        var rng = Engine3DFixtures.Seeded(seed: 9)
        let side = Hand.Side.right, truth = gripTruth(side)
        var picture = photo(truth, rng: &rng)
        picture.confidence[HandFit.landmark(.index, 3)] = 0.1
        picture.confidence[HandFit.landmark(.thumb, 1)] = 0.2
        picture.confidence[HandFit.landmark(.ring, 0)] = 0.25
        // Moved points: were they used, the fit would follow them.
        picture.points[HandFit.landmark(.index, 3)] += E.Vec2(0.2, 0.1)
        picture.points[HandFit.landmark(.thumb, 1)] += E.Vec2(-0.1, 0.2)
        picture.points[HandFit.landmark(.ring, 0)] += E.Vec2(0.05, -0.08)
        let fit = try XCTUnwrap(HandFit.fit(picture, size: size))
        XCTAssertEqual(fit.relaxed, [.index, .thumb, .ring])
        let skeleton = Hand.skeleton(size, side), relaxed = Hand.Shape(.relaxed).angles(side)
        for (i, joint) in skeleton.joints.enumerated().dropFirst() {
            if ["index", "thumb", "ring"].contains(where: { joint.name.hasPrefix($0) }) {
                XCTAssertEqual(fit.angles[i], relaxed[joint.name], joint.name)
            } else {
                XCTAssertLessThan(degrees(fit.angles[i].rotation, truth.angles[i].rotation), 1, joint.name)
            }
        }
        XCTAssertLessThan(degrees(fit.rotation, truth.rotation), 1)
        XCTAssertLessThan(fit.error, 1e-3, "the ignored points do not count")

        var palmless = photo(truth, rng: &rng)
        for i in [0, HandFit.landmark(.index, 0), HandFit.landmark(.middle, 0)] { palmless.confidence[i] = 0.1 }
        XCTAssertNil(HandFit.fit(palmless, size: size))
    }
}
