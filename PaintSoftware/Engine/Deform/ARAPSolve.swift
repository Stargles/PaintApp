import CoreGraphics
import Foundation

/// **The one ARAP local–global loop** (PUPPET_WARP.md §3.1).
///
/// Each iteration takes every triangle's closest rotation from its rest shape to where it is now (the
/// local step, a 2×2 polar decomposition each) and then solves for the vertices that best honour those
/// rotations and the data rows (the global step: two back-substitutions through a factorisation held by
/// the caller). The matrix never changes inside the loop, so a caller that keeps its factorisation pays
/// for assembly once per constraint set — registration, the in-between sheet, the lattice ring relax and
/// Puppet's pins all run this same loop.
nonisolated enum ARAPSolve {
    /// Where each vertex's anchor term pulls it.
    enum Anchors {
        /// The same positions every iteration (registration's similarity guess, Puppet's rest shape).
        case fixed([CGPoint])
        /// Wherever the vertex is at the start of the iteration — a damped step that holds nothing in
        /// place by itself.
        case current
    }

    /// The solved configuration, how many global solves it took, and whether the last one moved no
    /// vertex as far as `convergence` (false when the cap stopped it, or a solve failed).
    struct Result {
        let vertices: [CGPoint]
        let iterations: Int
        let converged: Bool
    }

    /// Run at most `iterations` local–global steps from `start`.
    ///
    /// - `rest`: the topology and the rest shape the rotations are measured from.
    /// - `factorization`: built over `rest` with the data rows `dataTargets` answers.
    /// - `dataTargets`: where each data row wants its point, given the current configuration — constant
    ///   for pins, re-matched every iteration for registration.
    /// - `convergence`: stop once no vertex moved more than this (max-norm) in one step; 0 runs every
    ///   iteration.
    ///
    /// - `rigidity`: 1 (the default) is as-rigid-as-possible — each triangle's target is its closest
    ///   rotation. Below 1 the target keeps `σ^(1 − rigidity)` of the triangle's own uniform scale `σ`
    ///   (the closest similarity's), so at 0 it is as-similar-as-possible: a cell may grow or shrink but
    ///   never shear. Puppet's Stiffness slider (owner, Dec 4, Q4). The matrix does not depend on it, so a
    ///   change needs no re-factorisation.
    ///
    /// A global solve that fails stops the loop and keeps the last good configuration.
    static func solve(rest: Lattice, factorization: DeformFactorization, start: [CGPoint],
                      iterations: Int, convergence: CGFloat = 0, anchors: Anchors, rigidity: CGFloat = 1,
                      dataTargets: (_ current: [CGPoint]) -> [CGPoint]) -> Result {
        let restVertices = rest.restConfiguration.vertices
        var current = start
        var done = 0
        var converged = false
        for _ in 0..<max(0, iterations) {
            let rotations = DeformFactorization
                .triangleTransforms(topology: rest, source: restVertices, target: current)
                .map { localTarget($0, rigidity: rigidity) }
            let pull: [CGPoint]
            switch anchors {
            case .fixed(let points): pull = points
            case .current: pull = current
            }
            guard let solved = factorization.solve(transforms: rotations, dataTargets: dataTargets(current),
                                                   anchors: pull) else { break }
            done += 1
            let moved = zip(solved, current).map { a, b in max(abs(a.x - b.x), abs(a.y - b.y)) }.max() ?? 0
            current = solved
            if moved < convergence { converged = true; break }
        }
        return Result(vertices: current, iterations: done, converged: converged)
    }

    /// The local step's target for one triangle whose rest-to-now map is `map`.
    static func localTarget(_ map: Matrix2x2, rigidity: CGFloat) -> Matrix2x2 {
        let polar = map.polar
        guard rigidity < 1 else { return polar.rotation }
        // The closest similarity's scale is trace(S)/2; kept positive so a crushed cell cannot flip it.
        let sigma = max((polar.scale.a + polar.scale.d) / 2, 1e-3)
        let k = pow(sigma, 1 - max(rigidity, 0))
        return polar.rotation * Matrix2x2(a: k, b: 0, c: 0, d: k)
    }
}
