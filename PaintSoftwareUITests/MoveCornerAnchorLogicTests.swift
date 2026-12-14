import XCTest
import SwiftUI
import UIKit

/// **A corner of the Move box moves that corner and holds the opposite one still** — the owner, Dec 14:
/// *"clicking and dragging the nodes scales from the center and not just that node."*
///
/// Both boxes are asked the same question through the values the overlays drive: the vector lasso
/// piece's `CanvasManager.moveBoxDrag`, then `nudgeVectorFloat` and the box as it is drawn after, and the
/// raster piece's `FloatingResizeDrag`, then `updateFloatingPose` and the piece's quad. The drag point is
/// the one the overlay hands over, so it goes through `HandleDrag.advance` — a second finger slows it to a
/// fifth (`PrecisionDrag`) and the anchor must hold either way.
@MainActor
final class MoveCornerAnchorLogicTests: XCTestCase {

    private static let tolerance: CGFloat = 0.01

    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// The point the overlay would act on for a finger travelling from `start` to `raw`, with or without
    /// a second finger held down on the way.
    private func effectivePoint(from start: CGPoint, to raw: CGPoint, precise: Bool) -> CGPoint {
        var touches = 1
        let assist = HandleDragAssist()
        assist.touchesDown = { _ in touches }
        var drag = HandleDrag("corner", touch: nil, at: start, precision: .slowsPoint, assist: assist)
        if precise {
            touches = 2
            _ = drag.advance(to: start)
        }
        return drag.advance(to: raw)
    }

    // MARK: - The vector lasso piece

    /// What was done to the box before the corner is grabbed.
    private enum Before: String, CaseIterable {
        case atRest, boxTurned, inkTurned, stretched, distorted
    }

    /// A lassoed piece of two strokes on a vector layer, lifted, then posed as `before` says.
    private func vectorPiece(_ before: Before) throws -> CanvasManager {
        let manager = CanvasFixture.manager(layerCount: 1)
        manager.addVectorLayer()
        let vector = try XCTUnwrap(manager.layers[manager.currentLayerIndex].cels[0].vector)
        for (a, b) in [(point(16, 20), point(44, 32)), (point(18, 40), point(40, 42))] {
            vector.addStroke(VectorStroke(
                id: UUID(), brush: TestBrushes.hardRound,
                color: CodableColor(red: 0, green: 0, blue: 0, alpha: 1), size: 4, opacity: 1,
                samples: [VectorSample(x: a.x, y: a.y, pressure: 1), VectorSample(x: b.x, y: b.y, pressure: 1)],
                composite: .paint))
        }
        let rect = CGRect(x: 8, y: 8, width: 48, height: 48)
        manager.selection = Selection(path: CGPath(rect: rect, transform: nil), bounds: rect)
        XCTAssertTrue(manager.beginVectorLassoMove(), "fixture precondition: the loop caught the strokes")

        switch before {
        case .atRest: break
        case .boxTurned: manager.turnVectorFloatBox(to: 0.5)
        case .inkTurned:
            var turned = try XCTUnwrap(manager.vectorFloat).frame.transform
            turned.rotation += 0.4
            manager.nudgeVectorFloat(to: turned)
        case .stretched:
            let frame = try XCTUnwrap(manager.vectorFloat).frame
            manager.nudgeVectorFloat(to: frame.transform, aspect: 2)
        case .distorted:
            manager.setTransformMode(.distort)
            let corner = try box(manager).corners[0]
            drag(manager, corner: 0, grab: corner, to: point(corner.x + 6, corner.y + 3))
            XCTAssertNotNil(manager.vectorFloat?.distort, "fixture precondition: a corner was pulled")
        }
        return manager
    }

    /// The box as it is drawn for the float as it rests.
    private func box(_ manager: CanvasManager) throws -> ObjectTransformFrame {
        let float = try XCTUnwrap(manager.vectorFloat)
        return CanvasManager.fittedFrame(of: float, at: ObjectTransformDrag.Pose(
            transform: float.frame.transform, aspect: float.frame.aspect, boxAngle: float.frame.boxAngle,
            stretchAxis: float.frame.stretchAxis, distort: float.distort))
    }

    /// One corner drag as `CanvasView` runs it: latch, one delta, one nudge.
    private func drag(_ manager: CanvasManager, corner: Int, grab: CGPoint, to target: CGPoint) {
        let handles: [ObjectTransformFrame.Handle] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
        guard let float = manager.vectorFloat else { return XCTFail("no float to drag") }
        let drag = CanvasManager.moveBoxDrag(of: float, handle: handles[corner], at: grab,
                                             freeform: manager.vectorFloatIsFreeform,
                                             distort: manager.vectorFloatIsDistort)
        let pose = drag.pose(draggedTo: target)
        manager.beginVectorFloatDrag()
        manager.nudgeVectorFloat(to: pose.transform, aspect: pose.aspect, stretchAxis: pose.stretchAxis,
                                 distort: .some(pose.distort))
    }

    /// Where the grabbed corner is asked to go: outward along the diagonal, with a sideways part that only
    /// Freeform can follow. The finger grabs a little off the node, as a finger does.
    private func travel(_ corners: [CGPoint], _ corner: Int) -> (grab: CGPoint, target: CGPoint) {
        let c = corners[corner], o = corners[(corner + 2) % 4]
        let grab = point(c.x + 1.5, c.y - 1)
        let out = point(c.x - o.x, c.y - o.y)
        return (grab, point(grab.x + out.x * 0.5 - out.y * 0.1, grab.y + out.y * 0.5 + out.x * 0.1))
    }

    private func assertVectorCornerHeld(freeform: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        for before in Before.allCases {
            for corner in 0..<4 {
                for precise in [false, true] {
                    let manager = try vectorPiece(before)
                    manager.setTransformMode(freeform ? .freeform : .uniform)
                    let was = try box(manager).corners
                    let (grab, raw) = travel(was, corner)
                    drag(manager, corner: corner, grab: grab,
                         to: effectivePoint(from: grab, to: raw, precise: precise))
                    let now = try box(manager).corners
                    let held = (corner + 2) % 4
                    let what = "\(freeform ? "Freeform" : "Uniform"), \(before.rawValue), corner \(corner), "
                        + "precise \(precise)"
                    XCTAssertEqual(distance(now[held], was[held]), 0, accuracy: Self.tolerance,
                                   "\(what): the opposite corner moved \(was[held]) → \(now[held])",
                                   file: file, line: line)
                    XCTAssertGreaterThan(distance(now[corner], was[corner]), precise ? 0.5 : 4,
                                         "\(what): the grabbed corner did not move", file: file, line: line)
                }
            }
        }
    }

    func testAUniformCornerDragOnAVectorPieceHoldsTheOppositeCorner() throws {
        try assertVectorCornerHeld(freeform: false)
    }

    func testAFreeformCornerDragOnAVectorPieceHoldsTheOppositeCorner() throws {
        try assertVectorCornerHeld(freeform: true)
    }

    /// Uniform: the grabbed corner lands where the finger took it (the same travel as the finger's, the
    /// grab's offset from the node carried along), at one factor for both axes.
    func testAUniformCornerGoesWhereTheFingerTakesItAlongTheDiagonal() throws {
        for before in [Before.atRest, .inkTurned, .stretched] {
            for corner in 0..<4 {
                let manager = try vectorPiece(before)
                manager.setTransformMode(.uniform)
                let was = try box(manager).corners
                let c = was[corner], o = was[(corner + 2) % 4]
                let grab = point(c.x - 2, c.y + 1)
                let step = point((c.x - o.x) * 0.4, (c.y - o.y) * 0.4)
                drag(manager, corner: corner, grab: grab, to: point(grab.x + step.x, grab.y + step.y))
                let now = try box(manager).corners
                XCTAssertEqual(distance(now[corner], point(c.x + step.x, c.y + step.y)), 0,
                               accuracy: Self.tolerance, "\(before.rawValue), corner \(corner)")
            }
        }
    }

    /// Dragged past the opposite corner the piece comes out on the other side of it, still held there.
    func testAVectorCornerDraggedPastTheOppositeCornerStaysHeldOnIt() throws {
        for freeform in [false, true] {
            for corner in 0..<4 {
                let manager = try vectorPiece(.atRest)
                manager.setTransformMode(freeform ? .freeform : .uniform)
                let was = try box(manager).corners
                let held = (corner + 2) % 4
                let c = was[corner], o = was[held]
                drag(manager, corner: corner, grab: c, to: point(o.x - (c.x - o.x), o.y - (c.y - o.y)))
                let now = try box(manager).corners
                let nearest = now.map { distance($0, o) }.min() ?? .infinity
                XCTAssertEqual(nearest, 0, accuracy: Self.tolerance,
                               "freeform \(freeform), corner \(corner): no corner of \(now) is on \(o)")
                let centre = point(now.map(\.x).reduce(0, +) / 4, now.map(\.y).reduce(0, +) / 4)
                XCTAssertLessThan((centre.x - o.x) * (c.x - o.x) + (centre.y - o.y) * (c.y - o.y), 0,
                                  "freeform \(freeform), corner \(corner): the box stayed on the grabbed side")
            }
        }
    }

    // MARK: - The raster lasso piece

    private enum RasterBefore: String, CaseIterable {
        case atRest, turned, mirrored, stretched
    }

    private func rasterPiece(_ before: RasterBefore, mode: TransformMode) throws -> CanvasManager {
        let manager = CanvasFixture.manager(layerCount: 1)
        let rect = CGRect(x: 16, y: 24, width: 32, height: 16)
        CanvasFixture.setBakedContent(manager, layerIndex: 0, CanvasFixture.solidImage(.black, rect: rect))
        manager.selection = Selection(path: CGPath(rect: rect, transform: nil), bounds: rect)
        manager.setTransformMode(mode)
        manager.beginMove()
        manager.settleMove()
        var pose = try XCTUnwrap(manager.floatingPiece).transform
        switch before {
        case .atRest: return manager
        case .turned: pose.rotation = 0.5
        case .mirrored: pose.flipH = true
        case .stretched: pose.scaleX = 1.7; pose.scaleY = 0.6
        }
        move(manager, to: pose, quad: nil)
        return manager
    }

    /// One whole gesture on the raster box: the pose as the drag hands it over, then the lift.
    private func move(_ manager: CanvasManager, to pose: FloatingTransform, quad: Quad?) {
        manager.updateFloatingPose(transform: pose, distortQuad: quad)
        manager.moveBoxLifted()
    }

    private func midpoint(_ quad: Quad, edge: Int) -> CGPoint {
        // Edges 0 top, 1 right, 2 bottom, 3 left, between corners edge and edge + 1.
        let a = quad[edge], b = quad[(edge + 1) % 4]
        return point((a.x + b.x) / 2, (a.y + b.y) / 2)
    }

    func testARasterCornerDragHoldsTheOppositeCornerInBothModes() throws {
        for mode in [TransformMode.uniform, .freeform] {
            for before in RasterBefore.allCases {
                for corner in 0..<4 {
                    for precise in [false, true] {
                        let manager = try rasterPiece(before, mode: mode)
                        let piece = try XCTUnwrap(manager.floatingPiece)
                        let was = piece.canvasQuad
                        let grab = was[corner]
                        let out = point(was[corner].x - was[(corner + 2) % 4].x, was[corner].y - was[(corner + 2) % 4].y)
                        let raw = point(grab.x + out.x * 0.5, grab.y + out.y * 0.5)
                        let drag = try XCTUnwrap(FloatingResizeDrag(piece: piece, corner: corner))
                        move(manager, to: drag.transform(draggedTo: effectivePoint(from: grab, to: raw, precise: precise)),
                             quad: piece.distortQuad)
                        let now = try XCTUnwrap(manager.floatingPiece).canvasQuad
                        let held = (corner + 2) % 4
                        let what = "\(mode), \(before.rawValue), corner \(corner), precise \(precise)"
                        XCTAssertEqual(distance(now[held], was[held]), 0, accuracy: Self.tolerance, what)
                        XCTAssertGreaterThan(distance(now[corner], was[corner]), precise ? 0.5 : 4, what)
                    }
                }
            }
        }
    }

    func testAFreeformRasterEdgeDragHoldsTheOppositeEdge() throws {
        for before in RasterBefore.allCases {
            for edge in 0..<4 {
                for precise in [false, true] {
                    let manager = try rasterPiece(before, mode: .freeform)
                    let piece = try XCTUnwrap(manager.floatingPiece)
                    let was = piece.canvasQuad
                    let grab = midpoint(was, edge: edge)
                    let held = (edge + 2) % 4
                    let out = point(grab.x - midpoint(was, edge: held).x, grab.y - midpoint(was, edge: held).y)
                    let raw = point(grab.x + out.x * 0.5, grab.y + out.y * 0.5)
                    let drag = try XCTUnwrap(FloatingResizeDrag(piece: piece, edge: edge))
                    move(manager, to: drag.transform(draggedTo: effectivePoint(from: grab, to: raw, precise: precise)),
                         quad: piece.distortQuad)
                    let now = try XCTUnwrap(manager.floatingPiece).canvasQuad
                    let what = "\(before.rawValue), edge \(edge), precise \(precise)"
                    XCTAssertEqual(distance(midpoint(now, edge: held), midpoint(was, edge: held)), 0,
                                   accuracy: Self.tolerance, what)
                    XCTAssertGreaterThan(distance(midpoint(now, edge: edge), grab), precise ? 0.5 : 4, what)
                }
            }
        }
    }
}
