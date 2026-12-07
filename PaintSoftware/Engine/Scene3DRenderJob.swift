import Foundation

/// **The one-shot render** — FIGURE_3D.md §4.3: wakes what one picture needs (the scene from the layer's numbers,
/// the meshes from content, a renderer), renders the whole canvas window and lets everything go. Nothing of the
/// engine outlives `run`: the returned pixels are the caller's to keep (`Scene3DPictures`).
///
/// **Its class is the asker's** (§4.3): it runs inside the job that asked for the picture — a frame read (R1), the
/// bake (R3), a thumbnail (R2) — so `JobClass.current` is the class it is admitted as, and the asker's own
/// latest-wins key cancels it: `checkpoint` throws at the next tile once that job is stale (SCHEDULER rules 3–5).
/// The peak (picture, geometry, one tile) is admitted whole before anything is held; R2/R3 are refused whole.
nonisolated enum Scene3DRenderJob {

    /// What one picture is of: the layer's numbers at a frame, on a canvas, at a resolution.
    struct Request: Sendable {
        let scene: Scene3DLayer
        let frame: Int
        let canvas: Engine3D.CanvasSize
        let pixelsPerPoint: Float

        /// **What the picture is of, as the numbers stand** — the derived content's identity, which the main thread
        /// mints (`CanvasManager.scene3DCelContent`): the stored scene, the canvas and the resolution, hashed with no
        /// evaluation. Posing the figure to name it cost 0.5–4.9 ms a mint on the iPad 9 in Release and up to 18 ms
        /// in Debug (MEASURED Dec 7, `Scene3DOrbitBench`) — a thumbnail flush, a frame recipe, a leave — so the
        /// engine's `RenderIdentity`, the table's key, is computed off main only (`Scene3DPictures.key(for:)`).
        ///
        /// Complete (§2 ruling 4's inputs: geometry by body, every placement and joint angle, camera, lights,
        /// materials by switch, canvas, resolution) and finer than the key — two different numbers can draw one
        /// picture, never the reverse. **No frame**: the scene is already the one at the frame
        /// (`Scene3DLayer.resolved(atFrame:)`, the curves evaluated and dropped), so a hold or a pose on twos is one
        /// picture over every frame it covers (§2 ruling 3, §4.4).
        struct Numbers: Hashable, Sendable {
            let scene: Scene3DLayer
            let canvas: Engine3D.CanvasSize
            let pixelsPerPoint: Float
        }

        var numbers: Numbers { Numbers(scene: scene, canvas: canvas, pixelsPerPoint: pixelsPerPoint) }

        /// The scene posed — the one evaluation every consumer calls (§3.3). `scene` is already resolved at the frame
        /// through the app's `ChannelSource` (`Scene3DTracks`), so nothing is left to animate here. Never on the main thread
        /// (`Numbers`): `posedOnMain` counts the times it was, the load-independent pin of that.
        func posed() throws -> Engine3D.PosedScene {
            if Thread.isMainThread { Self.posedOnMain += 1 }
            return try scene.scene.posed(atFrame: Double(frame), channels: Scene3DTracks(tracks: scene.tracks))
        }

        nonisolated(unsafe) static var posedOnMain = 0

        /// The picture's name (§2 ruling 4): everything drawn, the canvas size and the resolution.
        func identity() throws -> Engine3D.RenderIdentity {
            Engine3D.RenderIdentity(posed: try posed(), canvas: canvas, pixelsPerPoint: pixelsPerPoint)
        }
    }

    /// The renderer refused the peak (R2/R3 only; an answer is never refused).
    struct Refused: Error, Equatable { let bytes: Int }

    /// Renders `request` as `jobClass`, polling `checkpoint` before the geometry and at every tile. The Metal
    /// backend where the machine has one; the CPU reference (§2 ruling 8) where it does not.
    static func run(_ request: Request, budget: MemoryBudget = .shared, as jobClass: JobClass = .current,
                    checkpoint: () throws -> Void) throws -> Engine3D.RGBA8Image {
        let posed = try request.posed()
        try checkpoint()
        let drawn = try Engine3D.RenderScene(posed: posed, canvas: request.canvas, meshes: request.scene.meshes())
        try checkpoint()
        let window = Engine3D.CanvasWindow.whole(request.canvas)
        if let metal = Engine3D.MetalRenderer() {
            do {
                return try metal.render(drawn, window: window, pixelsPerPoint: request.pixelsPerPoint,
                                        budget: budget, as: jobClass, checkpoint: checkpoint)
            } catch let refused as Engine3D.MetalRenderer.Refused {
                throw Refused(bytes: refused.bytes)
            }
        }
        let size = Engine3D.MetalRenderer.pictureSize(window: window, pixelsPerPoint: request.pixelsPerPoint)
        let peak = size.width * size.height * 4 * 3   // picture + colour and depth at one sample (INFERRED)
        return try budget.withPeak(peak, as: jobClass) { admitted in
            guard admitted else { throw Refused(bytes: peak) }
            var stop: Error?
            do {
                return try Engine3D.CPURenderer(sampling: .four).render(drawn, window: window,
                                                                        pixelsPerPoint: request.pixelsPerPoint,
                                                                        cancel: {
                    do { try checkpoint(); return false } catch { stop = error; return true }
                })
            } catch is CancellationError {
                throw stop ?? CancellationError()
            }
        }
    }
}
