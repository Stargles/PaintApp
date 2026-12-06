import XCTest

/// FIGURE_3D.md H2: the engine's damped least squares in a box (`Engine3D/Core/LeastSquares.swift`), the
/// solver under `HandFit`'s polish.
final class Engine3DLeastSquaresLogicTests: XCTestCase {
    typealias LS = Engine3D.BoxLeastSquares

    private func solver(_ residuals: @escaping ([Float]) -> [Float], lower: [Float], upper: [Float]) -> LS {
        LS(residuals: residuals, jacobian: LS.forwardDifferences(residuals, steps: Array(repeating: 1e-3, count: lower.count), upper: upper),
           lower: lower, upper: upper)
    }

    /// A curve through points it fits exactly is found from far away: y = a·e^(b·x) through five points
    /// of a = 2, b = −0.5, from a = 1, b = 0.
    func testANonlinearFitIsFoundExactly() {
        let xs: [Float] = [0, 0.5, 1, 2, 3]
        let residuals: ([Float]) -> [Float] = { p in xs.map { p[0] * exp(p[1] * $0) - 2 * exp(-0.5 * $0) } }
        let (x, cost) = solver(residuals, lower: [-10, -10], upper: [10, 10]).solve(from: [1, 0])
        XCTAssertEqual(x[0], 2, accuracy: 1e-3)
        XCTAssertEqual(x[1], -0.5, accuracy: 1e-3)
        XCTAssertLessThan(cost, 1e-8)
    }

    /// A parameter the box stops stays on its bound while the others still reach their best: minimise
    /// (x − 3)² + (y − x − 1)² + (z + 2)² with x ≤ 1 → x = 1, y = 2, z = −2. A parameter whose bounds are
    /// equal is held where it is.
    func testABoundStopsOneParameterAndTheRestStillMove() {
        let residuals: ([Float]) -> [Float] = { p in [p[0] - 3, p[1] - p[0] - 1, p[2] + 2, p[3] - 7] }
        let (x, _) = solver(residuals, lower: [-5, -5, -5, 0.25], upper: [1, 5, 5, 0.25]).solve(from: [0, 0, 0, 0.25])
        XCTAssertEqual(x[0], 1, accuracy: 1e-4)
        XCTAssertEqual(x[1], 2, accuracy: 1e-3)
        XCTAssertEqual(x[2], -2, accuracy: 1e-3)
        XCTAssertEqual(x[3], 0.25, "held")
    }

    /// A symmetric positive-definite system is solved; one that is not is refused.
    func testCholeskySolvesAndRefusesAnIndefiniteSystem() throws {
        let x = try XCTUnwrap(LS.solveSymmetric([[4, 2], [2, 3]], [2, 1]))
        XCTAssertEqual(x[0], 0.5, accuracy: 1e-12)
        XCTAssertEqual(x[1], 0, accuracy: 1e-12)
        XCTAssertNil(LS.solveSymmetric([[1, 2], [2, 1]], [1, 1]))
    }
}
