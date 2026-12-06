import Foundation

nonisolated extension Engine3D {
    /// Damped least squares (Levenberg–Marquardt) inside a box: minimises `½ Σ rᵢ(x)²` with each
    /// `x[j]` kept in `lower[j]…upper[j]`. A parameter whose bounds are equal is held. A step that would
    /// leave the box is clamped to it, and a parameter at a bound whose gradient points out of the box sits
    /// out of the next solve, so the rest still move. General: any fit of a model to measurements (§8's
    /// hand fit is the first user). The normal equations are solved in `Double`.
    struct BoxLeastSquares {
        /// The residuals at `x`.
        var residuals: ([Float]) -> [Float]
        /// The Jacobian at `x`, as columns — `columns[j][i] = ∂rᵢ/∂xⱼ` — given the residuals there.
        /// `forwardDifferences` builds one.
        var jacobian: ([Float], [Float]) -> [[Float]]
        var lower: [Float]
        var upper: [Float]
        var iterations = 60

        /// A Jacobian by forward differences, stepping parameter `j` by `steps[j]` (toward the box's inside).
        static func forwardDifferences(_ residuals: @escaping ([Float]) -> [Float], steps: [Float], upper: [Float])
            -> ([Float], [Float]) -> [[Float]] {
            { x, r in
                (0..<x.count).map { j in
                    var moved = x
                    let h = x[j] + steps[j] > upper[j] ? -steps[j] : steps[j]
                    moved[j] += h
                    return zip(residuals(moved), r).map { ($0 - $1) / h }
                }
            }
        }

        static func cost(_ r: [Float]) -> Double { r.reduce(0) { $0 + Double($1) * Double($1) } / 2 }

        /// The solution from `start` (clamped into the box first) and its cost.
        func solve(from start: [Float]) -> (x: [Float], cost: Double) {
            let n = start.count
            var x = (0..<n).map { min(max(start[$0], lower[$0]), upper[$0]) }
            var r = residuals(x)
            var cost = Self.cost(r)
            var damping = 1e-3
            for _ in 0..<iterations {
                let columns = jacobian(x, r)
                var gradient = [Double](repeating: 0, count: n)
                for j in 0..<n { gradient[j] = zip(columns[j], r).reduce(0) { $0 + Double($1.0) * Double($1.1) } }
                let free = (0..<n).filter { j in
                    lower[j] < upper[j] && !(x[j] <= lower[j] && gradient[j] > 0) && !(x[j] >= upper[j] && gradient[j] < 0)
                }
                guard !free.isEmpty else { break }
                var normal = [[Double]](repeating: [Double](repeating: 0, count: free.count), count: free.count)
                for (a, j) in free.enumerated() {
                    for (b, k) in free.enumerated() where b >= a {
                        let v = zip(columns[j], columns[k]).reduce(0) { $0 + Double($1.0) * Double($1.1) }
                        normal[a][b] = v
                        normal[b][a] = v
                    }
                }
                var improved = false
                while damping < 1e10 {
                    var damped = normal
                    for a in free.indices { damped[a][a] += damping * max(normal[a][a], 1e-12) }
                    guard let step = Self.solveSymmetric(damped, free.map { -gradient[$0] }) else { damping *= 10; continue }
                    var trial = x
                    for (a, j) in free.enumerated() { trial[j] = min(max(x[j] + Float(step[a]), lower[j]), upper[j]) }
                    let trialResiduals = residuals(trial)
                    let trialCost = Self.cost(trialResiduals)
                    if trialCost < cost {
                        improved = cost - trialCost > 1e-10 * max(cost, 1e-12)
                        x = trial
                        r = trialResiduals
                        cost = trialCost
                        damping = max(damping / 3, 1e-9)
                        break
                    }
                    damping *= 4
                }
                if !improved { break }
            }
            return (x, cost)
        }

        /// `A · x = b` for a symmetric positive-definite `A` (Cholesky), or nil when it is not.
        static func solveSymmetric(_ a: [[Double]], _ b: [Double]) -> [Double]? {
            let n = b.count
            var l = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
            for i in 0..<n {
                for j in 0...i {
                    var sum = a[i][j]
                    for k in 0..<j { sum -= l[i][k] * l[j][k] }
                    if i == j {
                        guard sum > 0 else { return nil }
                        l[i][i] = sum.squareRoot()
                    } else {
                        l[i][j] = sum / l[j][j]
                    }
                }
            }
            var y = b
            for i in 0..<n {
                for k in 0..<i { y[i] -= l[i][k] * y[k] }
                y[i] /= l[i][i]
            }
            for i in stride(from: n - 1, through: 0, by: -1) {
                for k in (i + 1)..<n { y[i] -= l[k][i] * y[k] }
                y[i] /= l[i][i]
            }
            return y
        }
    }
}
