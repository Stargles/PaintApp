import UIKit

/// **The 3D layer, offloaded** — FIGURE_3D.md §4.1's normal state: the layer is its numbers and its pictures; the
/// engine wakes only inside a one-shot render (`Scene3DRenderJob`) when a picture is asked for that the table does
/// not hold.
extension CanvasManager {

    /// What a 3D layer's picture at `frame` is of: its scene as it stands at `frame` (the curves evaluated,
    /// `Scene3DLayer.resolved(atFrame:)`), this canvas, and the Render Resolution knob's scale (RENDER.md §2.8 and
    /// §2.12: what is drawn is what is exported, never below the knob). Nil on any other layer.
    func scene3DRequest(forLayerAt index: Int, atFrame frame: Int) -> Scene3DRenderJob.Request? {
        guard layers.indices.contains(index), let scene = layers[index].layerScene3D?.resolved(atFrame: frame),
              let canvasSize else { return nil }
        return Scene3DRenderJob.Request(scene: scene, frame: frame,
                                        canvas: Engine3D.CanvasSize(width: Float(canvasSize.width),
                                                                    height: Float(canvasSize.height)),
                                        pixelsPerPoint: Float(renderResolution.scale))
    }

    /// **What a 3D layer's cel shows** — the `DerivedCelContent` seam (FIGURE_3D.md §1), so the leaf, the
    /// thumbnail, the flatten memo, the bake store's dedupe and the frame read all take the picture with no arm of
    /// their own. Nil for a cel of any other layer, on one kind test per layer.
    ///
    /// The identity is the request's numbers (`Scene3DRenderJob.Request.Numbers`), minted here on the main actor
    /// from the same request the render reads (`DerivedCelContent`'s rule) **with no evaluation** — the engine's
    /// key, which poses the figure, is the table's business off main (`Scene3DPictures.key(for:)`). A hold is one
    /// identity over every frame it covers, and a canvas resize or a knob change is a new one (the RENDER §3.8 size
    /// trap). The render runs where it is asked — off main, inside the asker's job and at its class — and on the
    /// main thread only reads what the table already holds.
    func scene3DCelContent(for cel: Cel, atFrame frame: Int) -> DerivedCelContent? {
        guard let index = layers.firstIndex(where: { $0.kind == .scene3D && $0.cels.contains { $0.id == cel.id } }),
              let request = scene3DRequest(forLayerAt: index, atFrame: frame) else { return nil }
        let pictures = scene3DPictures, numbers = request.numbers
        return DerivedCelContent(identity: AnyHashable(numbers)) { _, _ in
            let picture = Thread.isMainThread ? pictures.storedPicture(for: numbers) : pictures.picture(for: request) {
                try Scene3DRenderJob.run(request, checkpoint: { try JobContext.current?.checkpoint() })
            }
            return picture.map { UIImage(cgImage: $0) }
        }
    }
}
