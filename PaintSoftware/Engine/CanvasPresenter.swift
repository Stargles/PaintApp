/// **What the canvas shows changes whole, or not at all** — SCHEDULER.md rule 10, and the half of
/// SCHEDULER_DESIGN.md §2.1 that S1 builds.
///
/// The canvas is drawn by one whole picture (the baked frame, `BakedFrameWindow`) or by the merged
/// halves with the live hosts between them (SCHEDULER_DESIGN.md §6 S5), and each part draws its window
/// off the main thread into a back surface of its own (`WindowSurfaceView`). Left alone each part swaps
/// the moment its draw is done. While this presenter **holds** — a frame step, until the bake shows the
/// new frame — a part's finished draw is *parked* here instead of swapped, and the set goes up in one
/// call: every parked swap, and whatever the caller does alongside. Until then the last complete
/// picture stays (owner Q1, 2026-11-25). A part parks with `isCurrent`, its own "is this still the
/// picture I was asked for", so a picture parked for a frame a burst of steps has already left is
/// dropped, never shown. The caller decides when the set is complete; it does not decide what swaps.
///
/// Platform-free: parts are any objects, swaps are closures. `CanvasView.Coordinator` wraps
/// `present` in one Core Animation transaction.
@MainActor
final class CanvasPresenter {

    /// Whether a part's new picture waits for the set.
    private(set) var isHolding = false
    private var parked: [ObjectIdentifier: (isCurrent: () -> Bool, swap: () -> Void, drop: () -> Void)] = [:]
    /// Called after a part parks, so the caller can ask whether the set is complete.
    var onPark: (() -> Void)?
    /// How many sets have gone up — `presented:` on `canvas.host`.
    private(set) var setsPresented = 0

    /// From now, every part's new picture waits for the set.
    func hold() { isHolding = true }

    /// Parks `part`'s finished draw. A part parked again drops its older picture: only the newest of a
    /// part ever goes up. Only while holding — a part not held swaps on its own.
    func park(_ part: AnyObject, isCurrent: @escaping () -> Bool, swap: @escaping () -> Void,
              drop: @escaping () -> Void) {
        guard isHolding else { return swap() }
        parked.removeValue(forKey: ObjectIdentifier(part))?.drop()
        parked[ObjectIdentifier(part)] = (isCurrent, swap, drop)
        onPark?()
    }

    /// **The set goes up**: `alongside`, then every parked picture that is still current, in this one
    /// call, and the hold ends; a parked picture no longer wanted is dropped, never shown. The caller
    /// makes the call one transaction.
    func present(alongside: () -> Void = {}) {
        isHolding = false
        let parts = parked.values
        parked = [:]
        alongside()
        for part in parts { part.isCurrent() ? part.swap() : part.drop() }
        setsPresented += 1
    }
}
