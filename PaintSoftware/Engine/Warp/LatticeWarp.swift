import CoreGraphics
import Foundation

/// **Puppet's bend as a `PointWarp`** (PUPPET_WARP.md §3.4): a point of the rest lattice goes where its
/// cell's bilinear blend of the solved vertices puts it.
///
/// The rest lattice is an axis-aligned grid, so embedding a point is closed form (`Lattice.embedInRest`) and
/// costs the same as reading a held embedding — every point is embedded as it is asked for, which also
/// covers the curve control points and gradient ends `VectorWarp` hands in. Outside the rest grid the map is
/// the identity, as the protocol requires; the grid covers the lifted ink with a cell to spare, so no ink is
/// ever there.
nonisolated struct LatticeWarp: PointWarp {
    /// The grid at rest.
    let rest: Lattice
    /// The solved configuration, same topology.
    let bent: Lattice

    init(rest: Lattice, bent: Lattice) {
        precondition(rest.sharesTopology(with: bent), "a bend of another lattice")
        self.rest = rest.restConfiguration
        self.bent = bent
    }

    func map(_ point: CGPoint) -> CGPoint {
        guard rest.restBounds.contains(point) else { return point }
        return bent.warp(rest.embedInRest([point]))[0]
    }

    var changedBounds: CGRect { isIdentity ? .null : rest.restBounds }

    var isIdentity: Bool { bent.vertices == rest.vertices }
}
