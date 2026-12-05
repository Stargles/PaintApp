import CoreGraphics
import Foundation
import UIKit

/// **The lift of one Liquify gesture** (LIQUIFY.md §5): the whole gesture replayed once from the cel's original pixels
/// and points at full resolution, and the cel content that replay writes. `lift` runs on the lift's lane (R1), never on
/// main — it holds the canvas-sized work (the full-resolution resample and the new cel picture). Main only checks that
/// the cel is still the one the gesture began on and registers the answer as one undo step (`CanvasManager.landLiquify`).
///
/// Immutable: everything it reads was captured at touch-down (`LiquifySession`), so it can run beside the live lane.
final class LiquifyProcedure {
    let deformation: LiquifyDeformation
    let selectedIDs: Set<UUID>?
    let poses: [UUID: PoseMap]
    let pixelSnapshot: CelPixelSnapshot?
    /// The field's reach, in ink space: what the gesture can change.
    let window: CGRect
    /// Carries the field's ink space to the cel's pixel space (nil when they are the same).
    let pixelBridge: PoseMap?

    init(deformation: LiquifyDeformation, selectedIDs: Set<UUID>?, poses: [UUID: PoseMap],
         pixelSnapshot: CelPixelSnapshot? = nil, window: CGRect = .null, placement: CelContentPlacement = .identity) {
        self.deformation = deformation
        self.selectedIDs = selectedIDs
        self.poses = poses
        self.pixelSnapshot = pixelSnapshot
        self.window = window
        let bridge = (placement.backing ?? .identity).concatenating(placement.ink?.inverse ?? .identity)
        self.pixelBridge = bridge.isIdentity ? nil : bridge
    }

    /// The cel's pixels the gesture can change: `window` carried into pixel space, on the canvas.
    var backingWindow: CGRect? {
        guard let pixelSnapshot, let space = LiquifyDabs.Space(bridge: pixelBridge),
              let rect = space.pixelBounds(of: window) else { return nil }
        return rect.intersection(CGRect(origin: .zero, size: pixelSnapshot.size))
    }

    /// What the lift answers.
    enum Lift {
        /// The replay or the new cel picture could not be made: nothing is written, and the artist is told.
        case failed
        /// The gesture moved nothing.
        case unchanged
        /// What the cel becomes — `pixels` is nil where its pixels did not change; `elements` and `changed` are the
        /// ink after the gesture and the ids it moved (empty where no ink moved).
        case write(pixels: (raster: RasterLayerTexture, baked: RasterSource?)?, elements: [VectorElement], changed: Set<UUID>)
    }

    /// **The full-resolution replay, on the lift's lane.** `original` is the cel's ink at touch-down; `oldRaster` its
    /// raster tier and `holdsInk` whether it is a vector cel (whose pixels are its baked tier).
    func lift(_ original: [VectorElement], oldRaster: RasterLayerTexture, holdsInk: Bool) -> Lift {
        let field = LiquifyField(deformation)
        guard !field.isEmpty else { return .unchanged }
        let elements = VectorWarp.mapping(original, through: field, selectedIDs: selectedIDs, poses: poses)
        let changed = Set(zip(original, elements).compactMap { old, new in old.hasSameGeometry(as: new) ? nil : old.id })
        var pixels: (raster: RasterLayerTexture, baked: RasterSource?)?
        if let pixelSnapshot {
            guard let patch = pixelSnapshot.liquified(by: field, in: window, through: pixelBridge) else { return .failed }
            if patch.changed {
                guard let source = pixelSnapshot.committing(patch) else { return .failed }
                pixels = holdsInk
                    ? (RasterLayerTexture(size: oldRaster.size, residency: oldRaster.residency), source)
                    : (RasterLayerTexture(size: oldRaster.size, source: source,
                                          strokeCount: max(oldRaster.strokeCount, 1)), nil)
            }
        }
        guard pixels != nil || !changed.isEmpty else { return .unchanged }
        return .write(pixels: pixels, elements: elements, changed: changed)
    }
}
