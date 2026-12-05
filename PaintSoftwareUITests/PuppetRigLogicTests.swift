import XCTest
import CoreGraphics

/// Puppet's solver (PUPPET_WARP.md §7.1): pins on the ARAP lattice, solved by `ARAPSolve`.
final class PuppetRigLogicTests: XCTestCase {

    private struct PinRefused: Error { let point: CGPoint }

    /// A 200 × 30 pt arm lying along x.
    private let arm = CGRect(x: 0, y: 0, width: 200, height: 30)
    private let held = CGPoint(x: 10, y: 15)
    private let end = CGPoint(x: 190, y: 15)

    private func rig(_ ink: [CGRect]) -> PuppetRig {
        let bounds = ink.reduce(CGRect.null) { $0.union($1) }
        return PuppetRig(lattice: PuppetRig.lattice(covering: bounds, ink: ink))
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// The smallest signed-area ratio (now ÷ rest) over the active cells' triangles: ≤ 0 is an inversion.
    private func smallestAreaRatio(_ rig: PuppetRig) -> CGFloat {
        let now = rig.current, rest = rig.rest
        func area(_ v: [CGPoint], _ t: LatticeTriangle) -> CGFloat {
            let p = v[t.a], q = v[t.b], r = v[t.c]
            return (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
        }
        return rest.triangles.filter { rest.activeCells.contains($0.cell) }
            .map { area(now.vertices, $0) / area(rest.vertices, $0) }.min() ?? 0
    }

    /// Drag `pin` from where it is to `target` the way a finger does: frames of a few iterations each.
    private func drag(_ rig: PuppetRig, _ pin: PuppetRig.PinID, from start: CGPoint, to target: CGPoint) {
        for k in 1...20 {
            let f = CGFloat(k) / 20
            rig.solve(targets: [pin: CGPoint(x: start.x + (target.x - start.x) * f,
                                             y: start.y + (target.y - start.y) * f)], iterations: 8)
        }
        rig.solve(targets: [pin: target])
    }

    /// Drop a pin under the next free id.
    private func drop(_ rig: PuppetRig, at point: CGPoint) throws -> PuppetRig.PinID {
        let id = (rig.pins.map(\.id).max() ?? -1) + 1
        guard rig.dropPin(at: point, id: id) else { throw PinRefused(point: point) }
        return id
    }

    func testAPinIDIsNotTakenTwice() throws {
        let rig = rig([arm])
        XCTAssertTrue(rig.dropPin(at: held, id: 7))
        XCTAssertFalse(rig.dropPin(at: end, id: 7))
        XCTAssertEqual(rig.pins.count, 1)
        XCTAssertEqual(rig.factorizationCount, 2)
    }

    private func pinPoint(_ rig: PuppetRig, _ id: PuppetRig.PinID) -> CGPoint {
        rig.current.warp(rig.pins.first { $0.id == id }!.embedding)[0]
    }

    func testOnePinDraggedTranslatesEveryVertexRigidly() throws {
        let rig = rig([arm])
        let pin = try drop(rig, at: end)
        let delta = CGPoint(x: 40, y: -25)
        rig.solve(targets: [pin: CGPoint(x: end.x + delta.x, y: end.y + delta.y)])
        for (now, rest) in zip(rig.vertices, rig.rest.vertices) {
            XCTAssertEqual(now.x - rest.x, delta.x, accuracy: 0.01)
            XCTAssertEqual(now.y - rest.y, delta.y, accuracy: 0.01)
        }
    }

    func testHeldPinStaysAndDraggedPinLandsWithoutInvertingACell() throws {
        // Sixteen directions at the piece's own length. A drag that folds the arm back within half its
        // length of the held pin crushes the inside of the fold (§7.1's correction): left out.
        for k in 0..<16 {
            let angle = 2 * CGFloat.pi * CGFloat(k) / 16
            let target = CGPoint(x: end.x + 200 * cos(angle), y: end.y + 200 * sin(angle))
            guard distance(target, held) >= 100 else { continue }
            let rig = rig([arm])
            let a = try drop(rig, at: held)
            let b = try drop(rig, at: end)
            drag(rig, b, from: end, to: target)
            XCTAssertLessThan(distance(pinPoint(rig, a), held), 0.01, "held pin, direction \(k)")
            XCTAssertLessThan(distance(pinPoint(rig, b), target), 0.01, "dragged pin, direction \(k)")
            XCTAssertGreaterThan(smallestAreaRatio(rig), 0, "a cell inverted, direction \(k)")
        }
    }

    func testRemovingAPinReturnsTheRemainingPinsAnswer() throws {
        let target = CGPoint(x: 150, y: 120)
        let three = rig([arm])
        let a = try drop(three, at: held)
        let b = try drop(three, at: end)
        let c = try drop(three, at: CGPoint(x: 100, y: 15))
        drag(three, b, from: end, to: target)
        three.settle()
        XCTAssertTrue(three.isSettled)
        three.removePin(c)
        XCTAssertFalse(three.isSettled, "a removal unsettles the mesh")
        three.settle()
        XCTAssertTrue(three.isSettled)

        let two = rig([arm])
        _ = try drop(two, at: held)
        let b2 = try drop(two, at: end)
        drag(two, b2, from: end, to: target)
        two.settle()

        XCTAssertLessThan(distance(pinPoint(three, a), held), 0.01)
        for (p, q) in zip(three.vertices, two.vertices) {
            XCTAssertLessThan(distance(p, q), 0.05)
        }
    }

    /// **A removal stepped back puts the pin on the material point it held** (Q3's pin undo): after a
    /// restore the settled mesh is the one the removal left, and the restore costs one factorisation.
    func testARestoredPinHoldsItsOwnPointAndTheSettledBendComesBack() throws {
        let target = CGPoint(x: 150, y: 120)
        let rig = rig([arm])
        _ = try drop(rig, at: held)
        let b = try drop(rig, at: end)
        let c = try drop(rig, at: CGPoint(x: 100, y: 15))
        drag(rig, b, from: end, to: target)
        rig.settle()
        let bent = rig.vertices
        let cPoint = pinPoint(rig, c)
        rig.removePin(c)
        rig.settle()
        XCTAssertGreaterThan(zip(rig.vertices, bent).map { distance($0, $1) }.max() ?? 0, 1,
                             "PREMISE: taking the middle pin out moves the mesh")
        let factorized = rig.factorizationCount
        XCTAssertTrue(rig.restorePin(c))
        XCTAssertEqual(rig.factorizationCount, factorized + 1)
        XCTAssertFalse(rig.restorePin(c), "a pin is put back once")
        rig.solve(targets: [c: cPoint])
        rig.settle()
        for (p, q) in zip(rig.vertices, bent) { XCTAssertLessThan(distance(p, q), 0.05) }
        XCTAssertFalse(rig.restorePin(99), "no pin of that id was removed")
    }

    /// **The Stiffness slider** (owner, Dec 4, Q4): at 1 the arm pulled to half again its length keeps its
    /// cells' areas (as rigid as possible); at 0 it grows them (as similar as possible) — and changing it
    /// re-solves without a re-factorisation.
    func testStiffnessOneKeepsTheArmsAreaAndZeroLetsItStretch() throws {
        func meanAreaRatio(_ rig: PuppetRig) -> CGFloat {
            let now = rig.current, rest = rig.rest
            func area(_ v: [CGPoint], _ t: LatticeTriangle) -> CGFloat {
                let p = v[t.a], q = v[t.b], r = v[t.c]
                return (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
            }
            let ratios = rest.triangles.filter { rest.activeCells.contains($0.cell) }
                .map { area(now.vertices, $0) / area(rest.vertices, $0) }
            return ratios.reduce(0, +) / CGFloat(ratios.count)
        }
        let rig = rig([arm])
        _ = try drop(rig, at: held)
        let b = try drop(rig, at: end)
        drag(rig, b, from: end, to: CGPoint(x: 280, y: 15))
        rig.settle()
        let rigid = meanAreaRatio(rig)
        print("Puppet stiffness: mean area ratio rigid \(rigid)")
        let factorized = rig.factorizationCount
        rig.rigidity = 0
        XCTAssertFalse(rig.isSettled, "a stiffness change re-solves")
        rig.settle()
        XCTAssertEqual(rig.factorizationCount, factorized, "the matrix does not depend on the stiffness")
        let rubbery = meanAreaRatio(rig)
        print("Puppet stiffness: mean area ratio rubbery \(rubbery)")
        XCTAssertGreaterThan(rubbery, rigid + 0.3, "rubbery: the arm grows to span the pull where rigid thins")
    }

    func testRefactorizesOnlyOnDropAndRemoveNeverPerDragFrame() throws {
        let rig = rig([arm])
        XCTAssertEqual(rig.factorizationCount, 1, "once at creation, with no pins")
        _ = try drop(rig, at: held)
        let b = try drop(rig, at: end)
        let c = try drop(rig, at: CGPoint(x: 100, y: 15))
        drag(rig, b, from: end, to: CGPoint(x: 190, y: 100))
        rig.removePin(c)
        drag(rig, b, from: CGPoint(x: 190, y: 100), to: CGPoint(x: 150, y: 150))
        XCTAssertEqual(rig.factorizationCount, 1 + 3 + 1)
    }

    func testADragOnOneIslandLeavesTheOtherUnmoved() throws {
        let lower = CGRect(x: 0, y: 80, width: 200, height: 30)
        let rig = rig([arm, lower])
        _ = try drop(rig, at: held)
        let b = try drop(rig, at: end)
        drag(rig, b, from: end, to: CGPoint(x: 190, y: -60))
        XCTAssertGreaterThan(distance(pinPoint(rig, b), end), 70, "the dragged arm bent")
        let lowerCells = rig.rest.embedInRest([CGPoint(x: 100, y: 95)]).cellIndex[0]
        XCTAssertTrue(rig.rest.activeCells.contains(lowerCells))
        let (i00, _, _, _) = rig.rest.corners(ofCell: lowerCells)
        XCTAssertLessThan(distance(rig.vertices[i00], rig.rest.vertices[i00]), 1e-6, "the other island moved")
        for (index, rest) in rig.rest.vertices.enumerated() where rest.y >= 70 {
            XCTAssertLessThan(distance(rig.vertices[index], rest), 1e-6, "vertex \(index) of the lower island moved")
        }
    }

    func testAPinOutsideTheInkIsRefused() {
        let lower = CGRect(x: 0, y: 80, width: 200, height: 30)
        let rig = rig([arm, lower])
        XCTAssertFalse(rig.dropPin(at: CGPoint(x: 100, y: 55), id: 0), "between the islands is no ink")
        XCTAssertFalse(rig.dropPin(at: CGPoint(x: 900, y: 15), id: 1), "outside the mesh")
        XCTAssertEqual(rig.factorizationCount, 1)
    }
}
