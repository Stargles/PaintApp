import CoreGraphics
import Foundation
import UIKit

/// **The lift of one Liquify gesture** (LIQUIFY.md §5): the whole gesture replayed once from the cel's original pixels
/// and points at full resolution, and the cel content that replay writes. `lift` runs on the lift's lane (R1), never on
/// main — it holds the canvas-sized work (the new cel picture, resampled a tile at a time, `CelPixelSnapshot.liquified`). Main only checks that
/// the cel is still the one the gesture began on and registers the answer as one undo step (`CanvasManager.landLiquify`).
///
/// Immutable: everything it reads was captured at touch-down (`LiquifySession`), so it can run beside the live lane.
final class LiquifyProcedure {
    let deformation: LiquifyDeformation
    let selectedIDs: Set<UUID>?
    let poses: [UUID: PoseMap]
    let pixelSnapshot: CelPixelSnapshot?
    /// Carries the field's ink space to the cel's pixel space (nil when they are the same).
    let pixelBridge: PoseMap?

    init(deformation: LiquifyDeformation, selectedIDs: Set<UUID>?, poses: [UUID: PoseMap],
         pixelSnapshot: CelPixelSnapshot? = nil, placement: CelContentPlacement = .identity) {
        self.deformation = deformation
        self.selectedIDs = selectedIDs
        self.poses = poses
        self.pixelSnapshot = pixelSnapshot
        let bridge = (placement.backing ?? .identity).concatenating(placement.ink?.inverse ?? .identity)
        self.pixelBridge = bridge.isIdentity ? nil : bridge
    }

    /// What the lift answers.
    enum Lift {
        /// The replay or the new cel picture could not be made: nothing is written, and the artist is told.
        case failed
        /// The memory manager refused the new cel picture or a tile's working memory: nothing is written, and the
        /// artist is told it was memory.
        case refused
        /// Taken back before it finished (`cancel`): nothing is written and nothing is said.
        case cancelled
        /// The gesture moved nothing.
        case unchanged
        /// What the cel becomes — `pixels` is nil where its pixels did not change; `elements` and `changed` are the
        /// ink after the gesture and the ids it moved (empty where no ink moved).
        case write(pixels: (raster: RasterLayerTexture, baked: RasterSource?)?, elements: [VectorElement], changed: Set<UUID>)
    }

    /// **The full-resolution replay, on the lift's lane.** `original` is the cel's ink at touch-down; `oldRaster` its
    /// raster tier and `holdsInk` whether it is a vector cel (whose pixels are its baked tier). `cancel` is checked
    /// between the pixel tiles (SCHEDULER.md rule 4).
    func lift(_ original: [VectorElement], oldRaster: RasterLayerTexture, holdsInk: Bool,
              cancel: CancelToken? = nil) -> Lift {
        let field = LiquifyField(deformation)
        guard !field.isEmpty else { return .unchanged }
        let elements = VectorWarp.mapping(original, through: field, selectedIDs: selectedIDs, poses: poses)
        let changed = Set(zip(original, elements).compactMap { old, new in old.hasSameGeometry(as: new) ? nil : old.id })
        var pixels: (raster: RasterLayerTexture, baked: RasterSource?)?
        if let pixelSnapshot {
            switch pixelSnapshot.liquified(by: field, through: pixelBridge, isCancelled: { cancel?.isCancelled == true }) {
            case .failed: return .failed
            case .refused: return .refused
            case .cancelled: return .cancelled
            case .unchanged: break
            case .moved(let source):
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
