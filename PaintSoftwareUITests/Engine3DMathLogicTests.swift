import XCTest

/// FIGURE_3D.md E1: the engine's own math (`Engine3D/Core/Math.swift`) and its stable hash.
final class Engine3DMathLogicTests: XCTestCase {
    typealias E = Engine3D

    /// Right-handed quarter turns: about +Y, +Z goes to +X; about +X, +Y goes to +Z; about +Z, +Y goes
    /// to −X. The quaternion and its matrix agree.
    func testQuarterTurnsAreRightHanded() {
        let cases: [(E.Vec3, E.Vec3, E.Vec3)] = [
            (E.Vec3(0, 1, 0), E.Vec3(0, 0, 1), E.Vec3(1, 0, 0)),
            (E.Vec3(1, 0, 0), E.Vec3(0, 1, 0), E.Vec3(0, 0, 1)),
            (E.Vec3(0, 0, 1), E.Vec3(0, 1, 0), E.Vec3(-1, 0, 0)),
        ]
        for (axis, v, expected) in cases {
            let q = E.Quat(axis: axis, degrees: 90)
            assertNear(q.rotate(v), expected, accuracy: 1e-6, "rotate about \(axis)")
            assertNear(q.matrix.transformDirection(v), expected, accuracy: 1e-6, "matrix about \(axis)")
        }
    }

    /// `a * b` turns by `b` first: +X turned a quarter about +Z is +Y, then a quarter about +X is +Z.
    func testQuatProductTurnsByTheRightOperandFirst() {
        let aboutX = E.Quat(axis: E.Vec3(1, 0, 0), degrees: 90), aboutZ = E.Quat(axis: E.Vec3(0, 0, 1), degrees: 90)
        assertNear((aboutX * aboutZ).rotate(E.Vec3(1, 0, 0)), E.Vec3(0, 0, 1), accuracy: 1e-6)
        assertNear(((aboutX * aboutZ).matrix).transformDirection(E.Vec3(1, 0, 0)),
                    (aboutX.matrix * aboutZ.matrix).transformDirection(E.Vec3(1, 0, 0)), accuracy: 1e-6)
    }

    /// A placement composes `T · Ry · Rx · Rz · S`: the point (1, 0, 0) scaled by 2, rolled 90° (→ +Y),
    /// pitched 90° (→ +Z), yawed 90° (→ +X), then moved by (1, 2, 3) lands at (3, 2, 3).
    func testPlacementComposesScaleRollPitchYawThenPosition() {
        let p = E.Placement(position: E.Vec3(1, 2, 3), yaw: 90, pitch: 90, roll: 90, scale: 2)
        assertNear(p.matrix.transformPoint(E.Vec3(1, 0, 0)), E.Vec3(3, 2, 3), accuracy: 1e-5)
    }

    /// A placement made from a turn turns as that turn does: yaw, pitch and roll read back off it, for
    /// turns all round, pitched past either pole's side.
    func testAPlacementFromATurnTurnsAsIt() {
        for (axis, degrees) in [(E.Vec3(1, 2, 3), Float(40)), (E.Vec3(-1, 0.2, 0.5), 170), (E.Vec3(0, 0, 1), -95), (E.Vec3(1, 0, 0), 80)] {
            let q = E.Quat(axis: axis, degrees: degrees)
            let p = E.Placement(position: E.Vec3(1, -2, 0.5), rotation: q)
            for v in [E.Vec3(1, 0, 0), E.Vec3(0, 1, 0), E.Vec3(0.3, -0.4, 2)] {
                assertNear(p.matrix.transformPoint(v), q.rotate(v) + E.Vec3(1, -2, 0.5), accuracy: 1e-5, "\(axis) \(degrees)")
            }
        }
    }

    func testInverseUndoesAPlacement() {
        let m = E.Placement(position: E.Vec3(-4, 0.5, 9), yaw: 33, pitch: -71, roll: 12, scale: 0.7).matrix
        for p in [E.Vec3(1, 2, 3), E.Vec3(-5, 0, 0.25)] {
            assertNear(m.inverse.transformPoint(m.transformPoint(p)), p, accuracy: 1e-5)
        }
        let product = m * m.inverse
        for (column, unit) in zip([product.c0, product.c1, product.c2, product.c3],
                                  [E.Vec4(1, 0, 0, 0), E.Vec4(0, 1, 0, 0), E.Vec4(0, 0, 1, 0), E.Vec4(0, 0, 0, 1)]) {
            for k in 0..<4 { XCTAssertEqual(column[k], unit[k], accuracy: 1e-5) }
        }
    }

    func testBoundsHoldTheirPointsAndEmptyIsEmpty() {
        let b = E.Bounds(points: [E.Vec3(1, -2, 3), E.Vec3(-1, 4, 0)])
        XCTAssertEqual(b.min, E.Vec3(-1, -2, 0))
        XCTAssertEqual(b.max, E.Vec3(1, 4, 3))
        XCTAssertFalse(b.isEmpty)
        XCTAssertTrue(E.Bounds(points: []).isEmpty)
    }

    /// The identity hash is FNV-1a 128: the published vector for "a", and a second string computed by a
    /// reference implementation. A seeded or truncated hash would not reproduce them.
    func testStableHasherIsFNV1a128() {
        func digest(_ s: String) -> String {
            var h = E.StableHasher()
            for byte in s.utf8 { h.combine(byte: byte) }
            return String(format: "%016llx%016llx", h.high, h.low)
        }
        XCTAssertEqual(digest("a"), "d228cb696f1a8caf78912b704e4a8964")
        XCTAssertEqual(digest("foobar"), "343e1662793c64bf6f0d3597ba446f18")
    }
}
