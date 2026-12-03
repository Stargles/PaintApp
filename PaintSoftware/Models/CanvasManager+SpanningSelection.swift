import UIKit

// **The Select panel's Copy, Duplicate, To New Layer (and Cut) with "All Layers" on** — TODO (15), the
// owner's rulings of Dec 2:
//
//  * *Copy*: "the picture as seen, all taken layers merged."
//  * *Duplicate / To New Layer*: "one new layer per source layer", and one Undo for the lot.
//
// Every bit of canvas-sized work — the merged composite, each raster layer's cut — is an R1 job off main
// (SCHEDULER.md §2/§3.2) admitted through `MemoryBudget`; main only splits the vector layers (as the
// folder Move does) and swaps pointers. A tap while one of these jobs is in flight is refused, not queued.
//
// A spanning Duplicate puts each copy on a new layer directly above its source (as To New Layer does)
// and then lifts the copies — only the copies — into one Move box, the way the single-layer Duplicate
// floats its piece. Undo takes the box back and then the copies.

extension CanvasManager {

    enum SpanningTransfer {
        /// The selection is copied onto new layers; the sources stay.
        case duplicate
        /// The selection moves onto new layers; the sources lose it.
        case moveToNewLayer

        var label: HistoryActionLabel {
            switch self {
            case .duplicate: return .duplicatePiece
            case .moveToNewLayer: return .moveToNewLayer
            }
        }
    }

    // MARK: Copy and Cut

    /// **Copy with every taken layer merged**, published to the pasteboard when the off-main composite
    /// lands. A loop copies the picture as seen (every visible layer's ink, through its folders, masks,
    /// blend modes and poses — no paper); a tapped set copies only the layer it lives on. The crop is the
    /// loop's bounding box, as the single-layer Copy's is. No native vector payload: a merged picture
    /// has no one layer's elements to carry.
    ///
    /// `thenClear` is Cut: the same copy, and when it has landed the same Clear across layers. A Cut
    /// refuses whole, before anything is copied, when a taken layer is a generated in-between.
    ///
    /// - Returns: whether the copy was started.
    @MainActor
    @discardableResult
    func copySpanningSelection(thenClear: Bool = false) -> Bool {
        let requested = selection
        guard !spanningActions.isBusy, commitAllInteractiveState(), let selection = requested,
              canvasSize != nil else { return false }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        let targets = selectionTargets(actedOnBy: selection, in: walk)
        guard !targets.isEmpty else { return false }
        if thenClear, targets.contains(where: { layers[$0.layerIndex].cels[$0.shown.index].interpolation != nil }) {
            raise(.cannotEditDerivedSelection)
            return false
        }
        guard let whole = makeFrameRecipe(atFrame: currentFrame, includeBackground: false, resolving: walk,
                                          including: Set(targets.map(\.layerIndex))) else {
            raise(.drawingSourceUnavailable)
            return false
        }
        // A tapped set is one layer's objects: the picture of that layer alone, through its own scope.
        let recipe = selection.isRegion ? whole
            : FrameRecipe(tree: targets.flatMap { walk.tree.copyContribution(ofLeaf: $0.layerIndex) ?? [] },
                          leaves: whole.leaves, maskStacks: whole.maskStacks, frame: whole.frame,
                          canvasSize: whole.canvasSize, background: nil, quality: whole.quality)
        let crop = selection.path.boundingBoxOfPath
        let path = selection.path
        spanningActions.request {
            return {
                let picture = Self.mergedPicture(recipe, crop: crop)
                return { [weak self] in
                    self?.finishSpanningCopy(picture, requestedPath: path, thenClear: thenClear)
                }
            }
        }
        return true
    }

    /// Off main: the frame's taken layers composited under the memory budget, cut to `crop`.
    private static func mergedPicture(_ recipe: FrameRecipe, crop: CGRect) -> UIImage? {
        guard let composite = recipe.composite() else { return nil }
        let frameBytes = composite.width * composite.height * 4
        // The composite is already held; the crop's redraw and the picture it hands back are the rest.
        guard let grant = MemoryBudget.shared.admit(frameBytes) else { return nil }
        defer { withExtendedLifetime(grant) {} }
        return PixelOps.copiedSubimage(of: UIImage(cgImage: composite, scale: 1, orientation: .up), in: crop)
    }

    private func finishSpanningCopy(_ picture: UIImage?, requestedPath: CGPath, thenClear: Bool) {
        guard let picture else { raise(.drawingSourceUnavailable); return }
        UIPasteboard.general.image = picture
        // Cut: the Clear half runs only on the selection the copy was taken from.
        if thenClear, let selection, selection.path == requestedPath, selectionSpansLayers {
            clearSelectionPixels()
        }
    }

    // MARK: Duplicate and To New Layer

    /// What the off-main cut needs from one raster target — values frozen on main.
    private struct RasterTransferInput {
        let layerID: UUID
        let celID: UUID
        let stored: PixelOps.FrozenCel
        /// The loop in the layer's own space (pulled back through the pose that shows it).
        let path: CGPath
        let raster: RasterLayerTexture
        let baked: RasterSource?
    }

    /// One raster target's cut; nil when the loop caught none of its pixels.
    private struct RasterTransferOutput {
        let piece: RasterSource
        let remainder: RasterSource
    }

    /// One layer's share of the transfer, planned before anything is written, so a refusal leaves the
    /// document untouched.
    private enum TransferPlan {
        case raster(layerID: UUID, celID: UUID, output: RasterTransferOutput)
        case vector(layerID: UUID, celID: UUID, moved: [VectorElement], remaining: [VectorElement],
                    canvas: VectorCanvas, before: [VectorElement])
    }

    /// **Duplicate and To New Layer with "All Layers" on.** Refuses whole when a taken layer is a
    /// generated in-between (as Clear and the folder Move do), then cuts the raster targets off main;
    /// the landing plans the vector targets, writes every new layer as one undo step and — for
    /// Duplicate — lifts the copies.
    func beginSpanningTransfer(_ kind: SpanningTransfer) {
        guard !MainActor.assumeIsolated({ spanningActions.isBusy }), structureUndoDepth == 0,
              gestureSnapshot == nil, commitAllInteractiveState(),
              let selection, let canvasSize else { return }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        let targets = selectionTargets(actedOnBy: selection, in: walk)
        guard !targets.isEmpty else { return }
        guard targets.allSatisfy({ layers[$0.layerIndex].cels[$0.shown.index].interpolation == nil }) else {
            raise(.cannotEditDerivedSelection)
            return
        }
        // Each source layer adds one child to its container.
        for container in Set(targets.map { layers[$0.layerIndex].parentFolderID }) {
            let count = targets.filter { layers[$0.layerIndex].parentFolderID == container }.count
            guard admitChildChange(inContainer: container, adding: count) else { return }
        }
        let inputs: [RasterTransferInput] = targets.compactMap { target in
            let layer = layers[target.layerIndex]
            guard layer.kind != .vector else { return nil }
            let cel = layer.cels[target.shown.index]
            let pose = inkPose(ofLayerAt: target.layerIndex, showing: target.shown.frame,
                               inheriting: target.shown.inheritedPose)
            return RasterTransferInput(layerID: layer.id, celID: cel.id,
                stored: PixelOps.FrozenCel(cel: cel, derived: nil, quality: .full),
                path: Self.layerSpacePath(selection.path, shownThrough: pose),
                raster: cel.raster, baked: cel.bakedImage)
        }
        let path = selection.path
        MainActor.assumeIsolated {
            spanningActions.request {
                return {
                    let cut = inputs.map { Self.cutRasterTransfer($0, canvasSize: canvasSize) }
                    return { [weak self] in
                        self?.finishSpanningTransfer(kind, inputs: inputs, cut: cut, requestedPath: path)
                    }
                }
            }
        }
    }

    /// Off main. `.failure` is a source that could not be read or memory that was not granted;
    /// `.success(nil)` is a layer the loop caught nothing on.
    private static func cutRasterTransfer(_ input: RasterTransferInput, canvasSize: CGSize)
        -> Result<RasterTransferOutput?, Error> {
        let canvasBytes = Int(canvasSize.width) * Int(canvasSize.height) * 4
        // The stored picture, the split's piece and its remainder: three canvases at the peak.
        guard let grant = MemoryBudget.shared.admit(canvasBytes * 3) else {
            return .failure(RasterResidency.Failure.unreadableBacking)
        }
        defer { withExtendedLifetime(grant) {} }
        do {
            guard let stored = PixelOps.rasterize(input.stored, canvasSize: canvasSize, quality: .full) else {
                return .failure(RasterResidency.Failure.unreadableBacking)
            }
            let split = try PixelOps.maskedPiece(image: stored, path: input.path,
                                                 using: input.raster.residency).get()
            guard PixelOps.opaqueContentBounds(try split.piece.resolveImage().get()) != nil else {
                return .success(nil)
            }
            return .success(RasterTransferOutput(piece: split.piece, remainder: split.remainder))
        } catch { return .failure(error) }
    }

    /// Main. Plans every layer, then writes them all inside one compound undo — unless the document
    /// moved on while the cut was being made, in which case the stale cut is dropped.
    private func finishSpanningTransfer(_ kind: SpanningTransfer, inputs: [RasterTransferInput],
                                        cut: [Result<RasterTransferOutput?, Error>], requestedPath: CGPath) {
        guard vectorFloat == nil, floatingPiece == nil, let selection,
              selection.path == requestedPath, selectionSpansLayers else {
            ActionRecorder.ifRecording { $0.model("spanningTransfer", "stale transfer dropped") }
            return
        }
        for input in inputs {
            guard let at = celIndices(forCel: input.celID, inLayer: input.layerID),
                  layers[at.layer].cels[at.cel].raster === input.raster,
                  layers[at.layer].cels[at.cel].bakedImage === input.baked else { return }
        }
        var rasterCuts: [UUID: RasterTransferOutput] = [:]
        for (input, result) in zip(inputs, cut) {
            switch result {
            case .failure: raise(.drawingSourceUnavailable); return
            case .success(nil): continue
            case .success(let output?): rasterCuts[input.celID] = output
            }
        }

        let walk = renderTreeAndPoses(atFrame: currentFrame)
        var plans: [TransferPlan] = []
        var caughtNothing: [(VectorCanvas, LassoLoops)] = []
        for target in selectionTargets(actedOnBy: selection, in: walk) {
            let layer = layers[target.layerIndex]
            if layer.kind != .vector {
                if let output = rasterCuts[layer.cels[target.shown.index].id] {
                    plans.append(.raster(layerID: layer.id, celID: layer.cels[target.shown.index].id, output: output))
                }
                continue
            }
            guard let found = vectorMoveTarget(displayed: target.shown, inLayer: target.layerIndex) else { continue }
            let loops = Self.lassoLoops(of: selection, posedBy: found.poses)
            guard let split = found.vector.splitForLassoMove(insideLoops: loops, membership: selectionMembership) else {
                caughtNothing.append((found.vector, loops))
                continue
            }
            guard !refusesToDamageAnAnimation(split.elements, movedIDs: split.insideIDs) else { return }
            let selected = split.elements.filter { split.insideIDs.contains($0.id) }
            guard !selected.isEmpty, let at = celIndices(forCel: found.celID, inLayer: found.layerID) else { continue }
            let cel = layers[at.layer].cels[at.cel]
            guard let moved = Self.bakedForTransfer(selected, through: Self.poseMappings(
                cel.transformTracks, atCelLocalFrame: target.shown.frame - cel.startFrame)) else { continue }
            plans.append(.vector(layerID: found.layerID, celID: found.celID, moved: moved,
                                 remaining: split.elements.filter { !split.insideIDs.contains($0.id) },
                                 canvas: found.vector, before: found.vector.elements))
        }
        guard !plans.isEmpty else {
            for (vector, loops) in caughtNothing { noteALassoThatCaughtNothing(vector: vector, loops: loops) }
            return
        }

        var newLayerIDs = Set<UUID>()
        withCompoundUndo(label: kind.label) {
            // Bottom to top: each copy goes directly above its own source, and a source's index is read
            // fresh because the copies under it have already moved it up.
            for plan in plans {
                switch plan {
                case .raster(let layerID, let celID, let output):
                    guard let source = layerIndex(ofID: layerID) else { continue }
                    commitRasterTransfer(sourceLayerID: layerID, celID: celID, insertAt: source + 1,
                                         piece: output.piece, remainder: kind == .moveToNewLayer ? output.remainder : nil,
                                         label: kind.label, clearsSelection: false)
                case .vector(let layerID, let celID, let moved, let remaining, let canvas, let before):
                    guard let source = layerIndex(ofID: layerID),
                          let canvasSize else { continue }
                    let sourceCel = layers[source].cels.first { $0.id == celID }
                    let cel = Cel(id: UUID(), startFrame: sourceCel?.startFrame ?? currentFrame,
                                  frameCount: sourceCel?.frameCount ?? 1,
                                  raster: .empty(size: canvasSize), vector: VectorCanvas(size: canvas.size, elements: moved))
                    let layer = Layer(id: UUID(), name: defaultLayerName(for: .vector), opacity: 1,
                                      isVisible: true, kind: .vector,
                                      parentFolderID: layers[source].parentFolderID, cels: [cel])
                    let edit = kind == .moveToNewLayer
                        ? VectorSelectionSourceEdit(vector: canvas, layerID: layerID, celID: celID,
                                                    before: before, after: remaining) : nil
                    recordVectorTransferInsertion(layer, at: source + 1, previousLayerID: layerID,
                                                  unchangedSource: edit == nil ? before : [], sourceEdit: edit,
                                                  label: kind.label, clearsSelection: false)
                }
                if let inserted = layers.indices.contains(currentLayerIndex) ? layers[currentLayerIndex].id : nil {
                    newLayerIDs.insert(inserted)
                }
            }
        }
        switch kind {
        case .moveToNewLayer:
            // As the single-layer arms: the selection goes with what it held, and the artist taps Move.
            self.selection = nil
        case .duplicate:
            // Lift the copies, and only the copies, into the one box. A tapped set names the sources'
            // cels, so it cannot find its copies: it is set down, as the single-layer Duplicate does.
            if selection.isRegion { beginSpanningMove(only: newLayerIDs) } else { self.selection = nil }
        }
    }
}
