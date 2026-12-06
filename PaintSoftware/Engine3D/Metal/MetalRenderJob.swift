import Foundation

nonisolated extension Engine3D.MetalRenderer {
    /// The memory manager refused the render's peak (an R2/R3 job; an answer is never refused).
    struct Refused: Error, Equatable {
        let bytes: Int
    }

    /// **A render as a scheduler job's work** (FIGURE_3D.md §4.2–§4.3, SCHEDULER.md rules 3 and 5): the job
    /// is admitted for its whole `peakBytes` before it holds anything — refused whole, holding nothing, when
    /// a later job does not fit — and every tile is a `checkpoint` (a job passes `JobContext.checkpoint`:
    /// it throws once the job is cancelled, and parks later work while a touch or an answer outranks it).
    /// The peak goes back when the render returns or throws; the picture it returns is the caller's to
    /// keep as an entry (A1's picture table).
    func render(_ scene: Engine3D.RenderScene, window: Engine3D.CanvasWindow, pixelsPerPoint: Float,
                budget: MemoryBudget = .shared, as jobClass: JobClass,
                checkpoint: () throws -> Void) throws -> Engine3D.RGBA8Image {
        let peak = peakBytes(scene, window: window, pixelsPerPoint: pixelsPerPoint)
        return try budget.withPeak(peak, as: jobClass) { admitted in
            guard admitted else { throw Refused(bytes: peak) }
            var stop: Error?
            do {
                return try render(scene, window: window, pixelsPerPoint: pixelsPerPoint, cancel: {
                    do { try checkpoint(); return false } catch { stop = error; return true }
                })
            } catch is CancellationError {
                throw stop ?? CancellationError()
            }
        }
    }
}
