import CoreGraphics
import Foundation

/// **Puppet's pins on the ARAP lattice** (PUPPET_WARP.md §3.2–§3.3).
///
/// A rest lattice over the piece, its active cells (where the ink is), and the pins: each pin is a point
/// embedded in the lattice — one `DeformDataRow` — with a target. Dropping or removing a pin changes the
/// constraint set and costs one re-factorisation; dragging one changes only its target, so each solve is a
/// few warm-started `ARAPSolve` iterations through the factorisation already held.
///
/// Only the active cells' triangles carry edge terms, so two arms that do not touch bend independently.
/// The anchor term pulls each vertex toward where it already is (`ARAPSolve.Anchors.current`): it only
/// regularises the step, so a converged answer is the pins' ARAP answer exactly — an anchor at rest made a
/// 200-pt arm dragged by one pin sag 0.05 pt at its far end — and an island with no pin stays where it is.
///
/// Not safe to use from two threads at once (it owns a `DeformFactorization`): one owner, one lane.
nonisolated final class PuppetRig {
    typealias PinID = Int

    struct Pin: Equatable {
        let id: PinID
        /// The pin's place in the lattice (one point: cell and bilinear coordinates).
        let embedding: LatticeEmbedding
        /// Where the pin is pulled.
        var target: CGPoint
    }

    /// The finest the mesh gets: a piece's long side over this many cells (PUPPET_WARP.md §3.2).
    static let cellsAcrossLongSide: CGFloat = 32
    /// …but never a cell smaller than this, in points.
    static let minimumCellSize: CGFloat = 4
    /// A pin's weight relative to a unit edge term — high enough that a dragged pin lands within 0.01 pt
    /// of its target however hard the rest of the piece pulls back (set by `PuppetRigLogicTests`).
    static let pinWeight: CGFloat = 1e5
    /// The anchor weight every vertex has: regularises each step and holds an unpinned island still.
    static let anchorWeight: CGFloat = 1e-6

    /// The mesh at rest, with the active cells marked.
    let rest: Lattice
    /// Where the mesh is now: the last solve's answer (rest until the first solve).
    private(set) var vertices: [CGPoint]
    /// The pins in the order they were dropped.
    private(set) var pins: [Pin] = []
    /// Pins taken out, by id, with their place in the lattice — so a pin action stepped back (owner, Dec 4,
    /// Q3) puts a removed pin back on the material point it held, wherever the bend has carried that since.
    private var removedPins: [PinID: Pin] = [:]
    /// How stiff the piece is: 1 as rigid as possible (the default, Q4), 0 as similar as possible
    /// (`ARAPSolve.localTarget`). Changing it re-solves; the factorisation stays.
    var rigidity: CGFloat = 1 {
        didSet { if rigidity != oldValue { isSettled = false } }
    }
    /// How many times the system has been factorised — once at creation, then once per drop or removal;
    /// never per drag (PUPPET_WARP.md §7.1).
    private(set) var factorizationCount = 0

    /// Whether the last solve converged: false after any pin edit until a solve has. ARAP's local–global
    /// loop creeps on a bend (hundreds of iterations to settle after a pin is removed, MEASURED in
    /// `PuppetRigLogicTests`), so the lane keeps solving in short calls until this is true.
    private(set) var isSettled = true

    private let cells: Set<Int>
    private let edges: [DeformEdgeTerm]
    private var factorization: DeformFactorization?

    /// The mesh as it is now.
    var current: Lattice { rest.withVertices(vertices) }

    /// A rig over `lattice`'s rest configuration; its `activeCells` say where the ink is (empty: all cells).
    /// Factorises once, with no pins.
    init(lattice: Lattice) {
        let rest = lattice.restConfiguration
        self.rest = rest
        self.vertices = rest.vertices
        let cells = rest.activeCells.isEmpty ? Set(0..<rest.cellCount) : rest.activeCells
        self.cells = cells
        self.edges = DeformFactorization.edgeTerms(topology: rest, source: rest.vertices, cells: cells)
        refactorize()
    }

    /// The rest lattice for a piece whose content spans `bounds`, with the cells `ink` touches marked
    /// active and dilated by one cell.
    static func lattice(covering bounds: CGRect, ink: [CGRect]) -> Lattice {
        let side = max(bounds.width, bounds.height)
        let cell = max(side / cellsAcrossLongSide, minimumCellSize)
        var lattice = Lattice(covering: [CGPoint(x: bounds.minX, y: bounds.minY),
                                         CGPoint(x: bounds.maxX, y: bounds.maxY)],
                              targetCellSize: cell, padding: 1)
        var touched = Set<Int>()
        for rect in ink where !rect.isNull {
            let c0 = Int(((rect.minX - lattice.restOrigin.x) / cell).rounded(.down))
            let c1 = Int(((rect.maxX - lattice.restOrigin.x) / cell).rounded(.down))
            let r0 = Int(((rect.minY - lattice.restOrigin.y) / cell).rounded(.down))
            let r1 = Int(((rect.maxY - lattice.restOrigin.y) / cell).rounded(.down))
            guard c1 >= 0, r1 >= 0, c0 < lattice.cols, r0 < lattice.rows else { continue }
            for row in max(r0, 0)...min(r1, lattice.rows - 1) {
                for col in max(c0, 0)...min(c1, lattice.cols - 1) { touched.insert(row * lattice.cols + col) }
            }
        }
        var dilated = touched
        for index in touched {
            let col = index % lattice.cols, row = index / lattice.cols
            for dr in -1...1 {
                for dc in -1...1 {
                    let c = col + dc, r = row + dr
                    guard c >= 0, r >= 0, c < lattice.cols, r < lattice.rows else { continue }
                    dilated.insert(r * lattice.cols + c)
                }
            }
        }
        lattice.activeCells = dilated
        return lattice
    }

    /// The pin nearest `point` within `radius` (in the mesh's current space), if any.
    func pin(near point: CGPoint, radius: CGFloat) -> PinID? {
        let shown = current
        var best: (PinID, CGFloat)?
        for pin in pins {
            let p = shown.warp(pin.embedding)[0]
            let d = hypot(p.x - point.x, p.y - point.y)
            if d <= radius, d < (best?.1 ?? .infinity) { best = (pin.id, d) }
        }
        return best?.0
    }

    /// Drop pin `id` at `point`, a point of the piece as it is shown now; it holds that point where it is.
    /// False — and no pin — when `point` is in no active cell of the mesh or `id` is taken. One
    /// re-factorisation. The caller names the pin, so the main thread can draw it before the lane has run.
    @discardableResult
    func dropPin(at point: CGPoint, id: PinID) -> Bool {
        let embedding = current.embedInCurrent([point])
        guard !pins.contains(where: { $0.id == id }), embedding.isInside(0, tolerance: 1e-6),
              cells.contains(embedding.cellIndex[0]) else { return false }
        pins.append(Pin(id: id, embedding: embedding, target: current.warp(embedding)[0]))
        refactorize()
        isSettled = false
        return true
    }

    /// Remove a pin. One re-factorisation; the mesh is re-solved by the next `solve`.
    func removePin(_ id: PinID) {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
        removedPins[id] = pins.remove(at: index)
        refactorize()
        isSettled = false
    }

    /// Put back pin `id`, removed earlier, on the lattice point it held — its target is where it was
    /// pulled when it went, until the next `solve` names another. False when no such pin was removed.
    /// One re-factorisation.
    @discardableResult
    func restorePin(_ id: PinID) -> Bool {
        guard !pins.contains(where: { $0.id == id }), let pin = removedPins.removeValue(forKey: id) else {
            return false
        }
        pins.append(pin)
        refactorize()
        isSettled = false
        return true
    }

    /// Move the given pins' targets and solve, warm-started from the last answer — at most `iterations`
    /// local–global steps, stopping once no vertex moves `convergence` in one. Only targets change, so no
    /// re-factorisation. Returns the solved mesh; `isSettled` says whether it converged.
    @discardableResult
    func solve(targets: [PinID: CGPoint] = [:], iterations: Int = 64, convergence: CGFloat = 1e-4) -> Lattice {
        for (id, target) in targets {
            guard let index = pins.firstIndex(where: { $0.id == id }) else { continue }
            pins[index].target = target
        }
        guard let factorization else { return current }
        let pinTargets = pins.map(\.target)
        let result = ARAPSolve.solve(rest: rest, factorization: factorization, start: vertices,
                                     iterations: iterations, convergence: convergence,
                                     anchors: .current, rigidity: rigidity) { _ in pinTargets }
        vertices = result.vertices
        isSettled = result.converged
        return current
    }

    /// Solve until settled, in calls of `iterations`, at most `limit` steps in all — the commit's solve.
    @discardableResult
    func settle(iterations: Int = 64, limit: Int = 6000) -> Lattice {
        var spent = 0
        repeat {
            solve(iterations: iterations)
            spent += iterations
        } while !isSettled && spent < limit
        return current
    }

    private func refactorize() {
        let rows = pins.map { DeformDataRow(lattice: rest, embedding: $0.embedding, index: 0,
                                            weight: PuppetRig.pinWeight) }
        factorization = DeformFactorization(vertexCount: rest.vertexCount, edges: edges, dataRows: rows,
                                            anchorWeights: [CGFloat](repeating: PuppetRig.anchorWeight,
                                                                     count: rest.vertexCount))
        factorizationCount += 1
    }
}
