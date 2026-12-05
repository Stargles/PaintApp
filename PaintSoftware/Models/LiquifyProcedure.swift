import CoreGraphics
import Foundation
import UIKit

/// One immutable Liquify tick owns its geometry, complete picture and presentation lifecycle.
/// Mutation boundaries settle the same memoized producer used by the held picture.
final class LiquifyProcedure {
    let deformation: LiquifyDeformation
    let selectedIDs: Set<UUID>?
    let poses: [UUID: PoseMap]
    let pixelSnapshot: CelPixelSnapshot?
    let window: CGRect
    let canvasSize: CGSize?
    let renderSource: VectorCanvas.Frozen?
    let placement: CelContentPlacement
    let pixelBridge: PoseMap?
    /// The cel's pixels the gesture can change: `window` carried into pixel space, on the canvas.
    var backingWindow: CGRect? {
        guard let pixelSnapshot, let space = LiquifyDabs.Space(bridge: pixelBridge),
              let rect = space.pixelBounds(of: window) else { return nil }
        return rect.intersection(CGRect(origin: .zero, size: pixelSnapshot.size))
    }
    private let lock = NSCondition()
    private var value: Resolved?
    private var presented = false
    private var rejected = false
    private var finish: ((Resolved, inout [UUID: Cel]) -> (() -> Void)?)?
    private var finishGeneration: UInt64 = 0
    private var cancelled = false
    private var computations = 0
    private var resolving = false

    init(deformation: LiquifyDeformation, selectedIDs: Set<UUID>?, poses: [UUID: PoseMap],
         pixelSnapshot: CelPixelSnapshot? = nil, window: CGRect = .null, canvasSize: CGSize? = nil,
         renderSource: VectorCanvas.Frozen? = nil, placement: CelContentPlacement = .identity) {
        self.deformation = deformation
        self.selectedIDs = selectedIDs
        self.poses = poses
        self.pixelSnapshot = pixelSnapshot
        self.window = window
        self.canvasSize = canvasSize
        self.renderSource = renderSource
        self.placement = placement
        let bridge = (placement.backing ?? .identity).concatenating(placement.ink?.inverse ?? .identity)
        self.pixelBridge = bridge.isIdentity ? nil : bridge
    }

    struct Resolved {
        let elements: [VectorElement]
        let shown: [VectorElement]
        let changed: Set<UUID>
        let pixels: CelPixelSnapshot.Patch?
        let computationFailed: Bool
        var failed: Bool { computationFailed || contentPicture?.hasFailed == true }
        let presentation: CelContentPicture.RenderedWindow?
        let contentPicture: CelContentPicture?
        let fieldIsEmpty: Bool
    }

    var isResolved: Bool { locked { value != nil } }
    var resolvedWindow: CGRect? { locked { value }?.contentPicture?.window }
    var hasFailed: Bool { locked { value }?.failed == true }
    var isPending: Bool { locked { finish != nil } }
    var isPresented: Bool { locked { presented } }
    var resolutionCount: Int { locked { computations } }
    var isResolving: Bool { locked { resolving } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    func resolve(_ original: [VectorElement]) -> [VectorElement] {
        resolved(original).elements
    }
    private func resolved(_ original: [VectorElement]) -> Resolved {
        lock.lock()
        while resolving { lock.wait() }
        if let value { lock.unlock(); return value }
        resolving = true
        computations += 1
        lock.unlock()
        let field = LiquifyField(deformation)
        let fieldIsEmpty = field.isEmpty
        let elements = VectorWarp.mapping(original, through: field, selectedIDs: selectedIDs, poses: poses)
        let pixels = fieldIsEmpty ? nil : pixelSnapshot?.liquified(by: field, in: window, through: pixelBridge)
        var failed = !fieldIsEmpty && pixelSnapshot != nil && pixels == nil
        let changed = Set(zip(original, elements).compactMap { old, new in
            old.hasSameGeometry(as: new) ? nil : old.id
        })
        let shown = shown(elements)
        let before = self.shown(original)
        var inkWindow = window.union(pixels.flatMap { patch in
            pixelBridge == nil ? patch.rect : pixelBridge?.mapped(CGPath(rect: patch.rect, transform: nil))?.boundingBoxOfPath
        } ?? .null)
        inkWindow = inkWindow.union(VectorCanvas.paintedBounds(of: before.filter { changed.contains($0.id) }))
            .union(VectorCanvas.paintedBounds(of: shown.filter { changed.contains($0.id) }))
        if let size = pixelSnapshot?.size ?? canvasSize {
            inkWindow = inkWindow.insetBy(dx: -1, dy: -1).integral.intersection(CGRect(origin: .zero, size: size))
        }
        var picture: CelContentPicture?
        var presentation: CelContentPicture.RenderedWindow?
        if !inkWindow.isNull, !inkWindow.isEmpty, let size = pixelSnapshot?.size ?? canvasSize {
            let ink: CelContentPicture.Ink?
            if renderSource != nil || !shown.isEmpty {
                let source = renderSource ?? VectorCanvas(size: size).freeze(quality: .full)
                ink = .ordinary(source: source, elements: shown, rewriting: changed.union(poses.keys))
            } else { ink = nil }
            picture = CelContentPicture(size: size, window: inkWindow, backing: pixelSnapshot,
                                        patch: pixels, ink: ink)
            if !failed { presentation = picture?.rendered(placement: placement, scale: 1) }
            failed = failed || presentation == nil
        }
        let result = Resolved(elements: elements, shown: shown, changed: changed, pixels: pixels,
                              computationFailed: failed, presentation: presentation, contentPicture: picture, fieldIsEmpty: fieldIsEmpty)
        lock.lock()
        value = result
        resolving = false
        lock.broadcast()
        lock.unlock()
        return result
    }
    func picture(_ original: [VectorElement]) -> [VectorElement] { resolved(original).shown }
    func presentation(_ original: [VectorElement], placement: CelContentPlacement) -> CelContentPicture.RenderedWindow? {
        guard placement == self.placement else { return nil }
        let result = resolved(original)
        return result.failed ? nil : result.presentation
    }
    func contentPicture(_ original: [VectorElement]) -> CelContentPicture? {
        let result = resolved(original)
        return result.failed ? nil : result.contentPicture
    }
    func didPresent() {
        lock.lock()
        presented = true
        let result = value
        lock.unlock()
        if let result {
            var staged: [UUID: Cel] = [:]
            prepareFinish(result, staging: &staged)?.commit()
        }
    }

    /// A failed validation completes the producer too. Its sole finish owner decides whether to
    /// discard an unchanged/invalid gesture or retain a refused final source for another attempt.
    func didReject() {
        guard hasFailed else { return }
        lock.lock()
        rejected = true
        let result = value
        lock.unlock()
        if let result {
            var staged: [UUID: Cel] = [:]
            prepareFinish(result, staging: &staged)?.commit()
        }
    }

    func finishWhenPresented(_ callback: @escaping (Resolved, inout [UUID: Cel]) -> (() -> Void)?) {
        lock.lock()
        guard !cancelled else { lock.unlock(); return }
        finish = callback
        finishGeneration &+= 1
        let ready = (presented || rejected) ? value : nil
        lock.unlock()
        if let ready {
            var staged: [UUID: Cel] = [:]
            prepareFinish(ready, staging: &staged)?.commit()
        }
    }

    /// The same finish preparation serves the normal presenter and an explicit edit boundary.
    /// It does not consume the callback or its window; a later tool may still refuse admission.
    func preparePending(_ original: [VectorElement], staging: inout [UUID: Cel])
        -> (commit: () -> Void, isCurrent: () -> Bool)? {
        prepareFinish(resolved(original), staging: &staging)
    }

    private func prepareFinish(_ result: Resolved, staging: inout [UUID: Cel])
        -> (commit: () -> Void, isCurrent: () -> Bool)? {
        lock.lock()
        let callback = cancelled ? nil : finish
        let generation = finishGeneration
        lock.unlock()
        guard let callback, let commit = callback(result, &staging) else { return nil }
        let isCurrent = { [weak self] in
            guard let self else { return false }
            self.lock.lock(); defer { self.lock.unlock() }
            return !self.cancelled && self.finishGeneration == generation && self.finish != nil
        }
        let landing = { [weak self] in
            guard let self, isCurrent() else { return }
            commit()
            self.lock.lock()
            if self.finishGeneration == generation {
                self.finish = nil
                self.finishGeneration &+= 1
            }
            self.lock.unlock()
        }
        return (landing, isCurrent)
    }

    @discardableResult
    func settlePending(_ original: [VectorElement]) -> Bool {
        var staged: [UUID: Cel] = [:]
        guard let prepared = preparePending(original, staging: &staged) else { return false }
        prepared.commit()
        return true
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        finish = nil
        finishGeneration &+= 1
    }
    func shown(_ resolved: [VectorElement]) -> [VectorElement] {
        CanvasManager.posed(resolved, by: poses)
    }
}
