import Foundation
import CoreGraphics

/// Immutable inputs to both warp lanes. No pixel buffers, solved meshes or display lists are
/// installed in the document. The span is already registered by Generate.
nonisolated struct InbetweenWarp {
    let layerID: UUID
    let identity: CelContentIdentity
    let recipe: InterpolationRecipe
    let subject: [VectorElement]
    let spans: [InbetweenSpan]
    let keys: [InbetweenCache.Key]
    let placement: CelContentPlacement

    func frame() -> DrawingCorrection.Frame? {
        var raw = recipe
        raw.correction = DrawingCorrection()
        let segment = InterpolationEvaluator.segment(of: raw, at: raw.t)
        guard let result = InterpolationEvaluator.evaluate(recipe: raw, at: raw.t,
            content: { _ in [] }, subject: subject, spans: spans) else { return nil }
        return DrawingCorrection.Frame(result, segment: segment.index,
            span: raw.mode == .generate ? spans[segment.index] : nil, bendingAt: segment.local)
    }

    func drawing(_ frame: DrawingCorrection.Frame) -> [VectorElement] {
        let correction = recipe.correction
        return (correction.lines.isEmpty ? frame.original : frame.applying(correction)).displayList
    }
}

extension CanvasManager {
    func inbetweenWarp(layerID: UUID, cel: Cel, placement: CelContentPlacement) -> InbetweenWarp? {
        guard let recipe = cel.interpolation, recipe.isWellFormed, let vector = cel.vector else { return nil }
        let (spans, keys) = inbetweenSpans(of: recipe, jobClass: .answer)
        guard !spans.contains(where: { $0 == nil }) else { return nil }
        return InbetweenWarp(layerID: layerID, identity: CelContentIdentity(cel), recipe: recipe,
                             subject: recipe.mode == .reproject ? vector.elements : [],
                             spans: spans.compactMap { $0 }, keys: keys, placement: placement)
    }

    /// A lift must not call beginCanvasEdit while it owns the live hold. Only this drawing changed,
    /// so keep only the two corrections on the undo stack. An edit to a source invalidates the lift.
    func landInbetweenWarp(_ correction: DrawingCorrection, on input: InbetweenWarp, label: HistoryActionLabel) {
        let layerID = input.layerID, celID = input.identity.celID
        guard let at = celIndices(forCel: celID, inLayer: layerID) else { return }
        let cel = layers[at.layer].cels[at.cel]
        guard CelContentIdentity(cel) == input.identity, let recipe = cel.interpolation,
              recipe.references == input.recipe.references, inbetweenSpans(of: recipe).keys == input.keys else { return }

        func install(_ drawing: DrawingCorrection, in manager: CanvasManager?) {
            guard let manager, let index = manager.celIndices(forCel: celID, inLayer: layerID) else { return }
            manager.layers[index.layer].cels[index.cel].interpolation?.correction = drawing
        }
        let before = recipe.correction
        install(correction, in: self)
        let bytes = (before.lines + correction.lines).reduce(0) { $0 + 256 + 16 * $1.knots.count }
        recordUndo(label: label, cost: bytes, undo: { [weak self] in install(before, in: self) },
                   redo: { [weak self] in install(correction, in: self) })
    }
}
