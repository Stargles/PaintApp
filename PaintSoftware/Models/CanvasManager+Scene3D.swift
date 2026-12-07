import UIKit

/// **The 3D layer, offloaded** — FIGURE_3D.md §4.1's normal state: the layer is its numbers and its pictures; the
/// engine wakes only inside a one-shot render (`Scene3DRenderJob`) when a picture is asked for that the table does
/// not hold.
extension CanvasManager {

    /// What a 3D layer's picture at `frame` is of: its scene, this canvas, and the Render Resolution knob's scale
    /// (RENDER.md §2.8 and §2.12: what is drawn is what is exported, never below the knob). Nil on any other layer.
    func scene3DRequest(forLayerAt index: Int, atFrame frame: Int) -> Scene3DRenderJob.Request? {
        guard layers.indices.contains(index), let scene = layers[index].layerScene3D, let canvasSize else { return nil }
        return Scene3DRenderJob.Request(scene: scene, frame: frame,
                                        canvas: Engine3D.CanvasSize(width: Float(canvasSize.width),
                                                                    height: Float(canvasSize.height)),
                                        pixelsPerPoint: Float(renderResolution.scale))
    }

    /// The picture's key for a request: its identity (§2 ruling 4) and its pixel size. Nil for a scene the engine
    /// cannot pose, which then draws nothing.
    static func scene3DKey(_ request: Scene3DRenderJob.Request) -> Scene3DPictures.Key? {
        guard let identity = try? request.identity() else { return nil }
        let size = Engine3D.MetalRenderer.pictureSize(window: .whole(request.canvas),
                                                      pixelsPerPoint: request.pixelsPerPoint)
        return Scene3DPictures.Key(identity: identity, width: size.width, height: size.height)
    }

    /// **What a 3D layer's cel shows** — the `DerivedCelContent` seam (FIGURE_3D.md §1), so the leaf, the
    /// thumbnail, the flatten memo, the bake store's dedupe and the frame read all take the picture with no arm of
    /// their own. Nil for a cel of any other layer, on one kind test per layer.
    ///
    /// The identity is the picture's key, minted here on the main actor from the same request the render reads
    /// (`DerivedCelContent`'s rule): a hold is one key over every frame it covers, and a canvas resize or a knob
    /// change is a new one (the RENDER §3.8 size trap). The render runs where it is asked — off main, inside the
    /// asker's job and at its class — and on the main thread only reads what the table already holds.
    func scene3DCelContent(for cel: Cel, atFrame frame: Int) -> DerivedCelContent? {
        guard let index = layers.firstIndex(where: { $0.kind == .scene3D && $0.cels.contains { $0.id == cel.id } }),
              let request = scene3DRequest(forLayerAt: index, atFrame: frame),
              let key = Self.scene3DKey(request) else { return nil }
        let pictures = scene3DPictures
        return DerivedCelContent(identity: AnyHashable(key)) { _, _ in
            let picture = Thread.isMainThread ? pictures.storedPicture(key) : pictures.picture(key) {
                try Scene3DRenderJob.run(request, checkpoint: { try JobContext.current?.checkpoint() })
            }
            return picture.map { UIImage(cgImage: $0) }
        }
    }
}
