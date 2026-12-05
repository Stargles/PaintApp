import SwiftUI

// MARK: - Interpolation: recipes and their undo mapping

extension CanvasManager {

    // MARK: - Undo bracket

    /// One undo step for an interpolation edit: the layer tree and the contents of any vector
    /// canvases the edit touches. `withStructureUndo` alone is not enough — it copies `[Layer]`, but
    /// `Cel.vector` is a class reference and gets shared rather than copied, wrong for a Commit that
    /// writes the frame's ink into the cel. Pass only the canvases actually affected. Defers to an enclosing scope like `withStructureUndo`.
    func withInterpolationUndo(label: HistoryActionLabel, touching canvases: [VectorCanvas] = [],
                               _ body: () -> Void) {
        guard structureUndoDepth == 0, gestureSnapshot == nil else {
            body()
            noteStructureWrite()
            return
        }
        // Bake a pending shape/fill first, so it lands as its own earlier step.
        guard beginCanvasEdit() else { return }

        let layersBefore = layers
        let elementsBefore = canvases.map { $0.elements }
        let sourcesBefore = RasterUndoCost.sources(in: layers).merging(
            RasterUndoCost.sources(elements: elementsBefore), uniquingKeysWith: { first, _ in first })

        // `defer` guards against `body` exiting early and leaving undo disabled.
        do {
            structureUndoDepth += 1
            defer { structureUndoDepth -= 1 }
            body()
        }

        let layersAfter = layers
        let elementsAfter = canvases.map { $0.elements }

        // What the body changed on each canvas, not the lists (TODO 16).
        let deltas = zip(elementsBefore, elementsAfter).map { VectorElementsDelta(from: $0, to: $1) }
        let cost = UndoCost.addingCost(4096, VectorUndoCost.bytes(of: deltas))
        let kept = RasterUndoCost.kept(from: sourcesBefore, to: RasterUndoCost.sources(in: layers).merging(
            RasterUndoCost.sources(elements: elementsAfter), uniquingKeysWith: { first, _ in first }))
        recordUndo(label: label, cost: cost, spillables: kept, undo: { [weak self] in
            self?.applyInterpolationState(layers: layersBefore, canvases: canvases, deltas: deltas, .undo)
        }, redo: { [weak self] in
            self?.applyInterpolationState(layers: layersAfter, canvases: canvases, deltas: deltas, .redo)
        })
        // This bracket raises `structureUndoDepth`, so a span change inside it (a video bake splits
        // the block under it) parks its crop here — and a bracket that parks must raise, or the next
        // unrelated step announces the crop as its own. TODO (62); see `flushPendingKeyframeCrop`.
        flushPendingKeyframeCrop()
    }

    private func applyInterpolationState(layers restoredLayers: [Layer], canvases: [VectorCanvas],
                                         deltas: [VectorElementsDelta], _ direction: VectorElementsDelta.Direction) {
        structureUndoDepth += 1
        defer { structureUndoDepth -= 1 }
        layers = restoredLayers
        for (canvas, delta) in zip(canvases, deltas) {
            canvas.elements = delta.applied(direction, to: canvas.elements)
            // Setters don't invalidate, so a wholesale assignment bumps the version itself.
            canvas.bumpVersion()
        }
    }

    // MARK: - Recipes

    /// Locates a cel by identity rather than by index, because a recipe outlives the timeline edits
    /// that renumber cels around it.
    func celIndices(forCel celID: UUID, inLayer layerID: UUID) -> (layer: Int, cel: Int)? {
        guard let layerIndex = layers.firstIndex(where: { $0.id == layerID }),
              let celIndex = layers[layerIndex].cels.firstIndex(where: { $0.id == celID })
        else { return nil }
        return (layerIndex, celIndex)
    }

    /// Attaches, replaces or (with nil) removes a cel's recipe. Removing one leaves whatever content
    /// the cel already had — a recipe derives content, it isn't the content, so dropping it must
    /// never delete a drawing.
    func setInterpolation(_ recipe: InterpolationRecipe?, forCel celID: UUID, inLayer layerID: UUID) {
        guard let at = celIndices(forCel: celID, inLayer: layerID) else { return }
        withInterpolationUndo(label: recipe == nil ? .removeInterpolation : .interpolate) {
            layers[at.layer].cels[at.cel].interpolation = recipe
        }
    }

    /// **The Timing slider's touch-down: the in-between's recipe is held** (TODO (179)) — its ticks move
    /// the held `t` and write nothing, and `commitInterpolationDrag` writes it once, as one undo step.
    func beginInterpolationDrag() {
        guard let at = interpolationTarget, let recipe = layers[at.layer].cels[at.cel].interpolation else { return }
        beginInterpolationHold(HeldInterpolation(layerID: layers[at.layer].id,
                                                 celID: layers[at.layer].cels[at.cel].id, recipe: recipe))
    }

    /// **One tick of the Timing slider: the in-between is at `t`** (clamped to the slider's range) — held,
    /// drawn by its host off the main thread, written nowhere. A value set with no drag open (VoiceOver's
    /// adjust, a scripted value) is a drag of one tick: held and written at once, one step.
    func setInterpolationT(_ t: CGFloat, forCel celID: UUID, inLayer layerID: UUID) {
        let t = min(max(t, 0), 1)
        guard var held = liveEdit?.interpolation, held.celID == celID else {
            guard let at = celIndices(forCel: celID, inLayer: layerID),
                  let recipe = layers[at.layer].cels[at.cel].interpolation else { return }
            beginInterpolationHold(HeldInterpolation(layerID: layerID, celID: celID, recipe: recipe))
            setInterpolationT(t, forCel: celID, inLayer: layerID)
            commitInterpolationDrag()
            return
        }
        held.recipe.t = t
        holdLiveEdit(.interpolation(held))
    }

    /// **The Timing slider's lift: the held `t` is written once**, as one step — none when it is where it
    /// began — and the hold is let go.
    func commitInterpolationDrag() {
        guard let held = liveEdit?.interpolation else { return }
        let t = held.recipe.t
        if let at = celIndices(forCel: held.celID, inLayer: held.layerID),
           let stored = layers[at.layer].cels[at.cel].interpolation?.t, abs(stored - t) > 1e-9 {
            withInterpolationUndo(label: .adjustTiming) { layers[at.layer].cels[at.cel].interpolation?.t = t }
        }
        endInterpolationHold()
    }

    /// **Opens an interpolation drag's hold** — settling what else is in flight first, as any edit that
    /// lands on the canvas does (`beginCanvasEdit`), and publishing once. The layer's host draws the
    /// in-between off the main thread while it is held (`HeldEdit.hostLayerID`), cut out of the merged
    /// pictures like any live host; the document — and so the merged pictures' key — moves only on the
    /// drag's commit.
    private func beginInterpolationHold(_ held: HeldInterpolation) {
        guard beginCanvasEdit() else { return }
        beginLiveEdit(.interpolation(held))
    }

    // MARK: - Editing at an in-between

    /// The interpolated cel a layer is showing at the playhead, or nil when it is showing an
    /// ordinary drawing. Gated on "the cel carries a recipe", not "interpolate mode is on" — an
    /// interpolated cel shows its derived in-between in every mode. By layer, not by cel, since the
    /// caller is a layer's own canvas view; deliberately not `interpolationTarget` (the current
    /// layer's cel) — a touch is answered by the view it landed in.
    func inBetweenCelID(inLayer layerID: UUID) -> UUID? {
        guard let layerIndex = layers.firstIndex(where: { $0.id == layerID }),
              let celIndex = activeCelIndex(inLayer: layerIndex, atFrame: currentFrame),
              layers[layerIndex].cels[celIndex].interpolation != nil
        else { return nil }
        return layers[layerIndex].cels[celIndex].id
    }

    /// The current layer is showing an interpolated cel at the playhead. Move is refused on one
    /// (`CanvasManager.toggleMove`): it would act on the cel's own empty `VectorCanvas`, which the
    /// evaluated image doesn't come from.
    var activeCelIsInBetween: Bool {
        guard layers.indices.contains(currentLayerIndex) else { return false }
        return inBetweenCelID(inLayer: layers[currentLayerIndex].id) != nil
    }

    /// Records a stroke drawn at the in-between. Returns false when the recipe cannot take it, and
    /// the caller should fall back to committing the stroke normally.
    /// `InterpolationEvaluator.planLocalEdit` embeds the stroke in the deformed lattice at `t`,
    /// grows the lattice by whole rings if it falls outside, and maps it back to rest space; this
    /// writes the result and gives it τ = `t` so it doesn't appear before the frame it was drawn at.
    /// Samples go in without the canvas→local transform the ordinary stroke path applies, since the
    /// pipeline works in the display lists' own space.
    @discardableResult
    func recordLocalEdit(canvasSpaceStroke stroke: VectorStroke,
                         forCel celID: UUID, inLayer layerID: UUID) -> Bool {
        guard let at = celIndices(forCel: celID, inLayer: layerID),
              let recipe = layers[at.layer].cels[at.cel].interpolation,
              let plan = InterpolationEvaluator.planLocalEdit(
                recipe: recipe, at: recipe.t, points: stroke.samples.map(\.point)),
              plan.restPoints.count == stroke.samples.count
        else { return false }

        var stored = stroke
        // The rest-space map is a lattice warp like `InterpolationEvaluator.warped`'s, so the same
        // `angleRotation: 0` claim applies and is made in the same words there.
        var i = -1
        stored.samples = stroke.samples.replacingPositions({ _ in i += 1; return plan.restPoints[i] },
                                                           angleRotation: 0)
        // Reprojected by a lattice warp, so a stored rest spine would be stale — `StrokePlacement.Source.retained`.
        stored.placement = stored.placement?.withoutStoredGeometry
        // τ = `t`: enforced by the evaluator's `t >= τ` test, so sliding earlier than where it was
        // drawn hides the edit again.
        stored.visibilityThreshold = recipe.t

        let edit = LocalEdit(stroke: stored)
        withInterpolationUndo(label: stroke.composite == .erase ? .eraseAtInBetween
                                                               : .drawAtInBetween) {
            // Grown lattices go back by reference, never index: a ring shifts every index.
            if let grown = plan.grownLattices {
                layers[at.layer].cels[at.cel].interpolation?.lattices = grown
            }
            layers[at.layer].cels[at.cel].interpolation?.localEdits.append(edit)
        }
        return true
    }

    // MARK: - Interpolate mode

    /// Enters interpolate mode with a clean reference selection.
    func enterInterpolateMode() {
        interpolationReferences.removeAll()
        isInterpolateMode = true
    }

    /// Leaves the mode and drops the reference selection. Recipes stay attached — the selection is a
    /// transient, the recipe is document content — so re-entering keeps every in-between working.
    func exitInterpolateMode() {
        isInterpolateMode = false
        interpolationReferences.removeAll()
    }

    func isInterpolationReference(celID: UUID, inLayer layerID: UUID) -> Bool {
        interpolationReferences.contains(CelRef(layerID: layerID, celID: celID))
    }

    /// Flags or unflags a cel as a keyframe — `InterpolateBar`'s Set as Reference. Not undoable:
    /// this is a selection, like which layer is current. The recipe that results from a selection
    /// is undoable, in one step (`interpolate(...)`).
    func toggleInterpolationReference(celID: UUID, inLayer layerID: UUID) {
        let ref = CelRef(layerID: layerID, celID: celID)
        if let existing = interpolationReferences.firstIndex(of: ref) {
            interpolationReferences.remove(at: existing)
        } else {
            interpolationReferences.append(ref)
        }
    }

    /// The flagged cels grouped into keyframes, in time order. Cels that start on the same frame are
    /// one keyframe: a flagged lineart cel and the flats cel under it become one reference holding
    /// both, so they warp through one lattice. Grouped by `startFrame` rather than overlap, which
    /// would fold a long held cel in with every short cel beside it.
    var interpolationKeyframes: [InterpolationReference] {
        var byFrame: [Int: [CelRef]] = [:]
        for ref in interpolationReferences {
            guard let at = celIndices(forCel: ref.celID, inLayer: ref.layerID) else { continue }
            byFrame[layers[at.layer].cels[at.cel].startFrame, default: []].append(ref)
        }
        return byFrame.keys.sorted().map { InterpolationReference(cels: byFrame[$0] ?? []) }
    }

    /// Resolves a `CelRef` to the display list that cel holds — the evaluator's `ContentProvider`.
    /// Passed as a closure rather than the evaluator reaching for `CanvasManager` itself, so render
    /// tests can run without a document.
    var interpolationContentProvider: InterpolationEvaluator.ContentProvider {
        { [weak self] ref in
            guard let self, let at = self.celIndices(forCel: ref.celID, inLayer: ref.layerID) else {
                return []
            }
            return self.layers[at.layer].cels[at.cel].vector?.elements ?? []
        }
    }

    // MARK: - Creating a recipe

    /// Why `interpolate(...)` declined, for a UI that has to say something more useful than nothing.
    enum InterpolationRefusal: Equatable {
        /// Fewer than two keyframes are flagged.
        case notEnoughReferences
        /// The target cel is itself one of the flagged keyframes.
        case targetIsAReference
        /// The target cel is not on a vector layer.
        case notAVectorLayer
        /// Every flagged keyframe is empty, so there is nothing to register.
        case referencesAreEmpty
        /// The target cel already derives from a recipe — Generate would stack a second one on top.
        case alreadyInterpolated
        /// Reproject was asked for on a cel with no drawing of its own to repose.
        case nothingToReproject
        /// Commit was asked for on a cel that derives from nothing — there is no frame to bake.
        case nothingToCommit
        /// Commit was asked for on a recipe `evaluate` cannot render, so there is no frame *yet*.
        case interpolationNotEvaluable

        var message: String {
            switch self {
            case .notEnoughReferences: return "Set at least two reference frames first."
            case .targetIsAReference: return "This frame is a reference. Pick a different frame."
            case .notAVectorLayer: return "Interpolation works on vector layers."
            case .referencesAreEmpty: return "The reference frames have nothing to interpolate."
            case .alreadyInterpolated: return "This frame is already interpolated."
            case .nothingToReproject: return "Reproject needs a drawing in this frame."
            case .nothingToCommit: return "Commit needs an interpolated frame."
            case .interpolationNotEvaluable: return "This interpolation is not ready to commit."
            }
        }
    }

    /// Whether `interpolate` would succeed for this cel, and why not if it would not.
    func interpolationRefusal(mode: InterpolationMode, layerIndex: Int, celIndex: Int) -> InterpolationRefusal? {
        guard layers.indices.contains(layerIndex),
              layers[layerIndex].cels.indices.contains(celIndex),
              layers[layerIndex].cels[celIndex].vector != nil else { return .notAVectorLayer }
        // Generate on a cel that already has a recipe would silently replace it. Reproject does not
        // inherit this refusal: re-running it re-registers the same linework and replaces nothing.
        if mode == .generate, layers[layerIndex].cels[celIndex].interpolation != nil {
            return .alreadyInterpolated
        }
        if mode == .reproject, layers[layerIndex].cels[celIndex].vector?.elements.isEmpty != false {
            return .nothingToReproject
        }
        let target = CelRef(layerID: layers[layerIndex].id, celID: layers[layerIndex].cels[celIndex].id)
        return referenceRefusal(excludingTarget: target)
    }

    /// The refusal about the references rather than the target, reusable by the playhead check for
    /// a cel that does not exist yet.
    private func referenceRefusal(excludingTarget target: CelRef?) -> InterpolationRefusal? {
        let keyframes = interpolationKeyframes
        guard keyframes.count >= 2 else { return .notEnoughReferences }
        if let target, interpolationReferences.contains(target) { return .targetIsAReference }
        let provider = interpolationContentProvider
        guard keyframes.contains(where: { !$0.cels.flatMap(provider).isEmpty }) else {
            return .referencesAreEmpty
        }
        return nil
    }

    // MARK: - The playhead as the target

    /// The cel every interpolate command acts on: the one under the playhead on the current layer.
    /// Nil for an empty slot, which Generate treats as "make one" (see `interpolateAtPlayhead`).
    var interpolationTarget: (layer: Int, cel: Int)? {
        let layerIndex = currentLayerIndex
        guard layers.indices.contains(layerIndex),
              let celIndex = activeCelIndex(inLayer: layerIndex, atFrame: currentFrame) else { return nil }
        return (layerIndex, celIndex)
    }

    /// Whether Generate/Reproject would succeed at the playhead, **including** the case where there
    /// is no block there yet and one would be created.
    func interpolationRefusalAtPlayhead(mode: InterpolationMode) -> InterpolationRefusal? {
        if let at = interpolationTarget {
            return interpolationRefusal(mode: mode, layerIndex: at.layer, celIndex: at.cel)
        }
        // No block at the playhead: Reproject has nothing of the artist's own to repose.
        if mode == .reproject { return .nothingToReproject }
        // A missing block is not a refusal for Generate — it creates one.
        guard layers.indices.contains(currentLayerIndex),
              layers[currentLayerIndex].kind == .vector else { return .notAVectorLayer }
        return referenceRefusal(excludingTarget: nil)
    }

    /// **Generate** — attach a recipe deriving this cel from the flagged keyframes. Does not write a
    /// display list into the cel: an in-between is derived, never stored, so moving the slider is a
    /// parameter change, not a regeneration. Baking is the separate, one-way **Commit** action.
    ///
    /// The recipe lands at once (one undo step); the spans it needs are built off the main thread as
    /// answers (`InbetweenCache`, TODO 40 step 3), cancelled if a key changes first, and the frame shows
    /// the nearer key, faded, until they land. Reproject still registers its lattice here, synchronously
    /// (step 5 re-bases it). Returns the refusal reason, or nil.
    @discardableResult
    func interpolate(mode: InterpolationMode, layerIndex: Int, celIndex: Int) -> InterpolationRefusal? {
        if let refusal = interpolationRefusal(mode: mode, layerIndex: layerIndex, celIndex: celIndex) {
            return refusal
        }
        let keyframes = interpolationKeyframes

        // Reproject registers the cel's own drawing against each keyframe.
        if mode == .reproject {
            let provider = interpolationContentProvider
            let frames = keyframes.map { Self.registrationPoints(of: $0.cels.flatMap(provider)) }
            let subject = Self.registrationPoints(of: layers[layerIndex].cels[celIndex].vector?.elements ?? [])
            guard let lattices = Self.registerReprojection(subject: subject, frames: frames) else {
                return .nothingToReproject
            }
            let recipe = InterpolationRecipe(references: keyframes, t: 0.5, mode: .reproject,
                                             lattices: lattices)
            // The structural bracket suffices: reprojection writes a value type and touches no stroke.
            withStructureUndo(label: .reproject) {
                layers[layerIndex].cels[celIndex].interpolation = recipe
            }
            return nil
        }

        let recipe = InterpolationRecipe(references: keyframes, t: 0.5, mode: mode)
        withInterpolationUndo(label: .interpolate) {
            layers[layerIndex].cels[celIndex].interpolation = recipe
        }
        _ = inbetweenSpans(of: recipe, jobClass: .answer, force: true)
        isRegisteringInterpolation = inbetweens.isBuilding
        return nil
    }

    /// **Generate/Reproject as the bar presses them** — act on the playhead, creating the block if
    /// there is not one there yet. The block and recipe land as one undo step: `addCel` and
    /// `interpolate` both defer to an enclosing bracket, so the outer bracket here is all it takes.
    @discardableResult
    func interpolateAtPlayhead(mode: InterpolationMode) -> InterpolationRefusal? {
        if let refusal = interpolationRefusalAtPlayhead(mode: mode) { return refusal }
        let layerIndex = currentLayerIndex
        if let at = interpolationTarget {
            return interpolate(mode: mode, layerIndex: at.layer, celIndex: at.cel)
        }
        let frame = currentFrame
        var result: InterpolationRefusal? = nil
        withInterpolationUndo(label: .interpolate) {
            guard addCel(layerIndex: layerIndex, startFrame: frame, frameCount: 1),
                  let celIndex = activeCelIndex(inLayer: layerIndex, atFrame: frame) else {
                result = .notAVectorLayer
                return
            }
            result = interpolate(mode: mode, layerIndex: layerIndex, celIndex: celIndex)
        }
        return result
    }

    // MARK: - Commit

    /// **Commit** — bake the frame this cel currently derives at into ordinary content and drop the
    /// recipe. One-way and explicit, but undoable. Also the missing link for Reproject on an
    /// in-between: a `.generate` cel stores no strokes of its own, so Generate → Commit → Reproject
    /// is how it becomes reposable. At `t = 0`/`t = 1` the keys come back bit for bit.
    ///
    /// **An answer off the main thread** (SCHEDULER.md rules 1–2): the frame is evaluated on the
    /// in-between lane and lands as one undo step, unless the cel, its recipe or a key changed first
    /// (then it is dropped: stale). Refused while the spans are still being built. Returns the refusal
    /// reason, or nil when the commit is on its way.
    @discardableResult
    func commitInterpolation(layerIndex: Int, celIndex: Int) -> InterpolationRefusal? {
        if let refusal = commitRefusal(layerIndex: layerIndex, celIndex: celIndex) { return refusal }
        let cel = layers[layerIndex].cels[celIndex]
        guard let recipe = cel.interpolation, let canvas = cel.vector else { return .nothingToCommit }
        let layerID = layers[layerIndex].id, celID = cel.id
        // The cel's own display list is the subject for reprojection, ignored for generation.
        let subject = recipe.mode == .reproject ? canvas.elements : []
        let (spans, keys) = inbetweenSpans(of: recipe, jobClass: .answer)
        var content: [CelRef: [VectorElement]] = [:]
        for ref in recipe.referencedCels { content[ref] = interpolationContentProvider(ref) }
        pendingInterpolationCommits += 1
        Scheduler.shared.submit(Job(key: JobKey("interpolation.commit", UUID()), jobClass: .answer,
                                    name: "commit in-between", group: InbetweenCache.group, work: { context in
            try context.checkpoint()
            return InterpolationEvaluator.evaluate(recipe: recipe, at: recipe.t, content: { content[$0] ?? [] },
                subject: subject, spans: spans).map(InterpolationEvaluator.flattened)
        }, land: { [weak self] baked in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingInterpolationCommits -= 1
                // Stale: the cel, its recipe or a key moved while the frame was being made.
                guard let baked, let at = self.celIndices(forCel: celID, inLayer: layerID),
                      let now = self.layers[at.layer].cels[at.cel].interpolation,
                      now.contentFingerprint == recipe.contentFingerprint, now.references == recipe.references,
                      self.inbetweenSpans(of: now).keys == keys,
                      let target = self.layers[at.layer].cels[at.cel].vector, target === canvas else { return }
                // `withInterpolationUndo`: the structure bracket would restore the recipe but none of the ink.
                self.withInterpolationUndo(label: .commitInterpolation, touching: [target]) {
                    target.elements = baked
                    target.bumpVersion()
                    self.layers[at.layer].cels[at.cel].interpolation = nil
                }
            }
        }))
        return nil
    }

    /// Whether `commitInterpolation` would be accepted, without performing it: cheap enough for an
    /// event handler (no evaluation). A Generate in-between whose spans have not landed is not ready.
    func commitRefusal(layerIndex: Int, celIndex: Int) -> InterpolationRefusal? {
        guard layers.indices.contains(layerIndex),
              layers[layerIndex].cels.indices.contains(celIndex),
              layers[layerIndex].cels[celIndex].vector != nil else { return .notAVectorLayer }
        guard let recipe = layers[layerIndex].cels[celIndex].interpolation else { return .nothingToCommit }
        guard recipe.isWellFormed, !inbetweenSpans(of: recipe, jobClass: .answer).spans.contains(where: { $0 == nil })
        else { return .interpolationNotEvaluable }
        return nil
    }

    /// Commit the cel under the playhead on the current layer — what the bar's button calls.
    @discardableResult
    func commitInterpolationAtPlayhead() -> InterpolationRefusal? {
        guard let at = interpolationTarget else { return .nothingToCommit }
        return commitInterpolation(layerIndex: at.layer, celIndex: at.cel)
    }

    /// Removes a cel's recipe, leaving whatever content it already had.
    func removeInterpolation(layerIndex: Int, celIndex: Int) {
        guard layers.indices.contains(layerIndex),
              layers[layerIndex].cels.indices.contains(celIndex),
              layers[layerIndex].cels[celIndex].interpolation != nil else { return }
        withStructureUndo(label: .removeInterpolation) {
            layers[layerIndex].cels[celIndex].interpolation = nil
        }
    }

    // MARK: - Registration

    /// **Reproject** — the target cel's own drawing, registered so its pose can slide along the A→C
    /// motion while its linework is never touched. A rest lattice is drawn over the subject, and every
    /// entry, including the first, is a fit of that grid to a reference — a `t = 0` rest endpoint
    /// would show a reprojected cel unposed and snap the instant the slider moved. Nil when there is
    /// nothing to repose or nothing to repose it along.
    static func registerReprojection(subject: [CGPoint], frames: [[CGPoint]]) -> [Lattice]? {
        guard !subject.isEmpty, frames.count >= 2 else { return nil }
        let rest = Lattice(covering: subject, targetCellSize: latticeCellSize(covering: subject), padding: 1)
        let ceiling = ARAPRegistration.Options().maxRegistrationSamples
        return frames.map { frame in
            // Nothing to target — "stay where it was drawn".
            guard !frame.isEmpty else { return rest }
            let cloud = ARAPRegistration.subsampled(frame, to: ceiling)
            return ARAPRegistration.fit(lattice: rest, source: subject, target: PointCloudIndex(cloud)).lattice
        }
    }

    /// Roughly ten cells across the longer side, floored so a small drawing doesn't get a grid finer
    /// than its own strokes. Sets registration cost, since ARAP factorises over lattice vertices.
    private static func latticeCellSize(covering points: [CGPoint]) -> CGFloat {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return 32 }
        return max(max(maxX - minX, maxY - minY) / 10, 8)
    }

    /// Every point a display list contributes to registration: a stroke's samples, a fill's path
    /// control points, a placed image's centre (all of it that can travel). A stroke's `lattice`
    /// parent walk is skipped — it duplicates the stroke's own path and would overweight a split
    /// piece's parent.
    static func registrationPoints(of elements: [VectorElement]) -> [CGPoint] {
        var points: [CGPoint] = []
        for element in elements {
            switch element {
            case .stroke(let stroke):
                points.append(contentsOf: stroke.samples.map(\.point))
            case .fill(let fill):
                guard let path = fill.cgPath else { continue }
                path.applyWithBlock { element in
                    let type = element.pointee.type
                    let count = type == .addQuadCurveToPoint ? 2 : (type == .addCurveToPoint ? 3 : (type == .closeSubpath ? 0 : 1))
                    for i in 0..<count { points.append(element.pointee.points[i]) }
                }
            case .image(let image):
                points.append(image.transform.position)
            case .video:
                // **Deliberately contributes nothing, for the text arm's reason exactly.**
                // `InterpolationEvaluator` passes a video through unwarped (see its element switch),
                // so a lattice sized to cover the video's rectangle would grow without anything
                // inside it moving — and a bigger lattice makes every *other* element's warp coarser.
                // VIDEO.md §4.2: a video is not interpolatable.
                continue
            case .stream:
                // The video arm's refusal: a stream is not interpolatable either.
                continue
            case .text:
                // Deliberately contributes nothing. `InterpolationEvaluator` passes text through
                // unwarped (see its element switch), so sizing the lattice to cover a text object
                // would only make the lattice bigger without anything inside it moving. Interpolating
                // text is future work — VECTOR_INTERPOLATION.md's list, not `ADD_TEXT.md` stage 3.
                continue
            }
        }
        return points
    }

    // MARK: - Evaluating for display

    /// The interpolated frame's pixels, or nil when the cel has no recipe or the recipe is not yet
    /// evaluable. Nil is "not yet", not an error — the caller should fall back to the cel's own
    /// content rather than show a failure. `at` overrides the recipe's stored `t` so a live drag can
    /// render without writing to the document on every tick.
    ///
    /// **One evaluation implementation, shared with the `ContentProvider` seam.** This is now a thin
    /// call through `derivedCelContent`, so the live canvas's in-between and the one a thumbnail,
    /// onion skin or export flattens are the same pixels by construction rather than by two call
    /// sites happening to pass the same arguments.
    ///
    /// **It has no caller in the app as of 2026-08-29** — `updateInterpolationPreviews` used to be
    /// the one, and now keys on the derivation and renders the one it is already holding rather than
    /// resolving a second from these ids. Kept because `at:` is the only way to evaluate an override
    /// `t` by cel id, which is the shape a live scrub wants, and because the interpolation tests
    /// address cels that way. A reader looking for what draws the canvas's in-between wants
    /// `derivedCelContent`, not this.
    func interpolatedImage(forCel celID: UUID, inLayer layerID: UUID, at t: CGFloat? = nil,
                           quality: RenderQuality = .full) -> UIImage? {
        guard let at = celIndices(forCel: celID, inLayer: layerID) else { return nil }
        let cel = layers[at.layer].cels[at.cel]
        return derivedCelContent(for: cel, atFrame: cel.startFrame, overridingT: t)?.render(quality)
    }

    // MARK: - The ContentProvider seam (VECTOR_INTERPOLATION item 18)

    /// This document's derivations, bound to `frame` — what a caller hands `PixelOps.rasterize` so
    /// that a derived cel stops flattening blank. See `CelContentProvider`.
    func celContentProvider(atFrame frame: Int, holding held: HeldEdit? = nil,
                            preparing cels: [UUID: Cel] = [:]) -> CelContentProvider {
        CelContentProvider(frame: frame) { [weak self] cel, frame, inherited in
            self?.derivedCelContent(for: cels[cel.id] ?? cel, atFrame: frame,
                inheriting: inherited, holding: held, preparing: cels)
        }
    }

    /// The provider at the playhead — the frame every caller that is showing "now" wants.
    var celContentProvider: CelContentProvider { celContentProvider(atFrame: currentFrame) }

    /// What `cel` displays when that is not what it stores: today, an interpolated in-between.
    ///
    /// **Returns nil on a field test before doing any work.** This is called for every cel of every
    /// rasterize, including in documents that have never seen the interpolation feature, so the
    /// no-recipe path must cost one optional test.
    ///
    /// ## The two halves are minted here together, and that is the anti-drift argument
    ///
    /// `DerivedCelContent.identity` has to carry every input `render` reads. Both are built from the
    /// same locals in the same twenty lines, so an input added to one is in front of the eyes of
    /// whoever adds it to the other — unlike `InterpolationPreviewKey`, which enumerates the same
    /// dependencies from a different file and has been wrong four times.
    ///
    /// ## The closure is deliberately pure
    ///
    /// The reference keyframes' display lists are **resolved now**, on the main actor, into a plain
    /// dictionary the closure captures — rather than capturing `interpolationContentProvider`, which
    /// reads `layers`. `FrameRecipe.resolveSources` calls `render` from `PixelOps.parallelMap`'s
    /// worker threads, and `[VectorElement]` is a value type with copy-on-write storage, so this
    /// costs a retain per reference rather than a copy of the ink.
    ///
    /// `overridingT` is for a live scrub, which evaluates without writing `t` to the document; it is
    /// part of the identity, so two positions of the slider are two cache entries and never one.
    ///
    /// ## `inheriting` — §4.4's container pose, and the one arm that declines it
    ///
    /// A transformation layer above this cel resolves to an affine in
    /// `CanvasManager.renderNodes` and arrives here. It reaches the **pose** arm, where it is composed
    /// onto every element after the cel's own channels.
    ///
    /// **The interpolation arm ignores it, and that is a stated refusal rather than an oversight.**
    /// §2.18 is the ruling that a derived in-between has no stable elements — its display list is
    /// computed — and `InterpolationEvaluator.render` answers with an *image* rather than with the
    /// elements a pose maps, so there is nothing here for §2.3's *"re-poses the vector objects"* to
    /// act on. The available alternative is to resample that image, which is the bitmap magnify §2.3
    /// exists to refuse. So an in-between under a transformation layer stays where the cel drew it,
    /// which is visible and wrong-looking rather than silently subtle, and it is the same shape as the
    /// two places Move is already refused outright on an interpolated cel. **Deliberately not folded
    /// into this arm's identity either**: the value is not read, and a field carried but unread mints
    /// a second cache entry per frame of a move for pixels that did not change.
    ///
    /// Note the *raster* half of a posed leaf never comes through here at all — `PixelOps.FrozenCel`
    /// carries the same pose and resamples the baked, stroke and fill tiers through the CTM (§2.12),
    /// so an interpolated cel's stored raster tiers do follow the move. It is only the evaluated
    /// in-between that does not.
    func derivedCelContent(for cel: Cel, atFrame frame: Int,
                           inheriting inherited: PoseMap? = nil,
                           overridingT overrideT: CGFloat? = nil,
                           holding held: HeldEdit? = nil,
                           preparing cels: [UUID: Cel] = [:]) -> DerivedCelContent? {
        // **Two derivation sources, and they are alternatives rather than a composition** —
        // KEYFRAMES.md §2.18. *"A derived in-between carries no object channels"*: its display list is
        // computed, so it has no stable elements to key, and Move is already refused outright on one
        // in two places. So a cel with a recipe takes the interpolation arm and its pose tracks are
        // ignored, which is the same answer `commitTransformPose` gives at the writer — refusing at
        // both ends is what stops the app reaching storage that renders nothing.
        //
        // The pose arm is tried second and answers nil on one `isEmpty` for every cel of every
        // rasterize in a document that has never been keyframed, which is the contract this whole
        // function is written to.
        guard let recipe = recipe(of: cel, holding: held?.interpolation), let canvasSize else {
            guard cel.interpolation == nil else { return nil }
            // **VIDEO.md §5's third branch**, and it is asked before the pose arm rather than beside
            // it because it is a *superset* of that arm: a video cel can be posed like any other, so
            // `videoCelContent` resolves the same channels through the same `posed(_:through:)` and
            // then resolves the frames as well. Two arms answering for one cel would be two
            // derivations for one picture, which is exactly the shape §4.5 warns about.
            //
            // It answers nil on one memoized `Bool` for a cel holding no video, which is every cel
            // of every document that has never imported one — this function's stated contract.
            //
            // **An animation group's graph drag holds the cel's tracks** (TODO (179)); both arms read them.
            let tracks = held?.groupPose?.transformTracks(ofCel: cel.id)
            return videoCelContent(for: cel, atFrame: frame, inheriting: inherited, tracks: tracks)
                ?? posedCelContent(for: cel, atFrame: frame, inheriting: inherited, tracks: tracks)
        }
        guard recipe.isWellFormed else { return nil }

        let t = overrideT ?? recipe.t
        let references = recipe.referencedCels
        func source(_ ref: CelRef) -> VectorCanvas? {
            guard let at = celIndices(forCel: ref.celID, inLayer: ref.layerID) else { return nil }
            return (cels[ref.celID] ?? layers[at.layer].cels[at.cel]).vector
        }
        var resolved: [CelRef: [VectorElement]] = [:]
        for ref in references { resolved[ref] = source(ref)?.elements ?? [] }
        let content: InterpolationEvaluator.ContentProvider = { resolved[$0] ?? [] }
        let size = canvasSize

        // A Generate in-between is drawn from its spans (`InbetweenSpan`), built off the main thread by
        // `InbetweenCache` and keyed by the keys' content versions. Until every span it needs has
        // landed, a preview (the drag's quality) shows the nearer key at half strength, under an
        // identity of its own, so the real frame replaces it the moment the build lands
        // (`inbetweenGeneration`) and is never confused with it in a cache (INTERPOLATION_V2 §4.4: main
        // never waits). **A full render is always the real frame** — export, a merge, a save's
        // thumbnail and the canvas's committed picture all ask for `.full`, off the main thread, and
        // none of them may keep a stand-in: it builds the spans itself, on the worker that asked
        // (`spans: nil`), at the cost of a second build in the moment before the cached one lands.
        if recipe.mode == .generate {
            let (spans, keys) = inbetweenSpans(of: recipe, source: source)
            let ready = !spans.contains { $0 == nil }
            let identity = InterpolatedCelIdentity(
                celID: cel.id, t: t, mode: recipe.mode.rawValue, spacing: recipe.spacing,
                localEditIDs: recipe.localEdits.map(\.id),
                references: references, keys: keys, ready: ready, lattices: [],
                subjectVersion: VectorOwnerVersion(cel.vector, version: cel.vector?.documentVersion),
                canvasWidth: Int(size.width.rounded()), canvasHeight: Int(size.height.rounded()))
            guard ready else {
                let segment = InterpolationEvaluator.segment(of: recipe, at: t)
                let nearer = recipe.references[segment.local < 0.5 ? segment.index : segment.index + 1]
                // The artist's own drawing at the in-between stays whole on the stand-in (it is not a
                // key's ink to fade, and an eraser among it must still punch).
                let shown = InterpolationEvaluator.displayList(nearer.cels.flatMap(content).map {
                    InterpolationEvaluator.ShownInk(element: $0, opacity: [Self.provisionalStrength])
                }) + recipe.localEdits.map { .stroke($0.stroke) }
                return DerivedCelContent(identity: AnyHashable(identity), isProvisional: true) { quality, resolution in
                    guard quality == .full else {
                        return VectorCanvas(size: size, elements: shown).render(quality: quality, resolution: resolution)
                    }
                    return InterpolationEvaluator.render(recipe: recipe, at: t, size: size, content: content,
                                                         quality: quality, spans: nil,
                                                         resolution: resolution)
                }
            }
            return DerivedCelContent(identity: AnyHashable(identity)) { quality, resolution in
                InterpolationEvaluator.render(recipe: recipe, at: t, size: size, content: content,
                                              quality: quality, spans: spans,
                                              resolution: resolution)
            }
        }

        // Reprojection: the cel's own drawing through the frame's lattice track (step 5 re-bases it).
        let subject = cel.vector?.elements ?? []
        let identity = InterpolatedCelIdentity(
            celID: cel.id, t: t, mode: recipe.mode.rawValue, spacing: recipe.spacing,
            localEditIDs: recipe.localEdits.map(\.id),
            references: references, keys: [], ready: true, lattices: recipe.lattices,
            // `documentVersion`, not `version`: a live stream frame must not mint a new pose
            // identity per tick — see `VectorCanvas.documentVersion`.
            subjectVersion: VectorOwnerVersion(cel.vector, version: cel.vector?.documentVersion),
            canvasWidth: Int(size.width.rounded()), canvasHeight: Int(size.height.rounded()))
        return DerivedCelContent(identity: AnyHashable(identity)) { quality, resolution in
            InterpolationEvaluator.render(recipe: recipe, at: t, size: size,
                                          content: content, subject: subject,
                                          quality: quality, resolution: resolution)
        }
    }

    /// How strongly the nearer key shows while an in-between's spans are being built.
    static let provisionalStrength: CGFloat = 0.5

    /// **The spans a Generate recipe's segments need**, one per gap between references, from the cache:
    /// nil where a span is not ready, in which case a build is asked for (`jobClass`, an answer when the
    /// artist just pressed Generate). `keys` name each span at its keys' content, which is what an
    /// identity naming the in-between has to carry. `source` resolves a referenced cel's ink.
    func inbetweenSpans(of recipe: InterpolationRecipe, jobClass: JobClass = .soon, force: Bool = false,
                        source: ((CelRef) -> VectorCanvas?)? = nil) -> (spans: [InbetweenSpan?], keys: [InbetweenCache.Key]) {
        guard recipe.mode == .generate, recipe.references.count >= 2 else { return ([], []) }
        let source = source ?? { [unowned self] ref in
            self.celIndices(forCel: ref.celID, inLayer: ref.layerID).flatMap { self.layers[$0.layer].cels[$0.cel].vector }
        }
        var spans: [InbetweenSpan?] = [], keys: [InbetweenCache.Key] = []
        for index in 0..<(recipe.references.count - 1) {
            let a = recipe.references[index].cels, c = recipe.references[index + 1].cels
            let key = InbetweenCache.Key(slot: .init(a: a, c: c), versions: (a + c).map {
                let canvas = source($0)
                return InbetweenCache.Version(owner: canvas?.residencyID, version: canvas?.version ?? -1)
            })
            keys.append(key)
            spans.append(inbetweens.span(for: key, keyA: a.flatMap { source($0)?.elements ?? [] },
                                         keyC: c.flatMap { source($0)?.elements ?? [] },
                                         jobClass: jobClass, force: force))
        }
        return (spans, keys)
    }

    /// **What a cel holding a video shows** — VIDEO.md stage 3, and the third derivation source
    /// beside interpolation's and the pose's.
    ///
    /// ## It is the pose arm plus the frame map, not a rival to it
    ///
    /// A video element is movable like any other (KEYFRAMES §3.4 rules `animationGroupID` onto every
    /// kind), so a cel can hold both a video and transform channels, and one cel must have one
    /// derivation. This resolves the channels exactly as `posedCelContent` does — the same
    /// `poseMappings`, the same `posed(_:through:inheriting:)`, the same canonical geometry — and then
    /// resolves each video's source frame on top. `posedCelContent` is unreached for such a cel and
    /// `derivedCelContent` says so at the call site.
    ///
    /// ## The map is read here and the pixels are read in the thunk
    ///
    /// `VideoFrameMap.sourceTime` is pure arithmetic over the element and the frame, so it runs on
    /// the main actor beside the identity that has to name its answer — §4.5's "minted together from
    /// the same locals" rule, which is what stops the identity and the render disagreeing about which
    /// instant this frame is. The **decode** is inside the thunk, on whatever queue resolved the
    /// recipe, because it is the expensive half and a memo hit must not pay it.
    ///
    /// ## A frame that has not arrived is the placeholder, not a failure
    ///
    /// An asset that will not open or has no frame draws stage 2's placeholder in the identical
    /// rect. A closed client or a read retired by pressure instead declines the whole render, so a
    /// temporary lifecycle refusal cannot become a successfully cached placeholder.
    ///
    /// ## What it deliberately does not cover
    ///
    /// A cel that carries an **interpolation recipe** never reaches here — `derivedCelContent` takes
    /// that arm first — so a video inside an in-between shows the placeholder. That is §4.2's refusal
    /// standing rather than a gap: `InterpolationEvaluator` passes a video through unwarped and
    /// answers with an image, so there is no element left for a frame map to resolve.
    func videoCelContent(for cel: Cel, atFrame frame: Int,
                         inheriting inherited: PoseMap? = nil,
                         tracks held: [String: TransformTrack]? = nil) -> DerivedCelContent? {
        guard let vector = cel.vector, vector.holdsVideo, let canvasSize else { return nil }
        let container = inherited.flatMap { $0.isIdentity ? nil : $0 }
        let mappings = Self.poseMappings(held ?? cel.transformTracks, atCelLocalFrame: frame - cel.startFrame)

        let suppressed = vector.suppressedElementIDs
        let elements = suppressed.isEmpty ? vector.elements
                                          : vector.elements.filter { !suppressed.contains($0.id) }

        // One cut per video still on the display list. A cel whose only video is suppressed under a
        // live lasso float has nothing to resolve, and answering nil hands it back to the pose arm
        // rather than minting a derivation that would draw the same pixels through a longer route.
        var cuts: [String: VideoCut] = [:]
        var times: [UUID: SourceTime] = [:]
        for element in elements {
            guard case .video(let video) = element else { continue }
            // TODO (105): `video.resolvedFrameRate`, not the document's live `fps` — see
            // `VectorVideoElement.mappedFrameRate`'s doc comment for why the live rate was the bug.
            let time = VideoFrameMap.sourceTime(of: video, atDocumentFrame: frame,
                                                celStartFrame: cel.startFrame,
                                                documentFPS: video.resolvedFrameRate)
            times[video.id] = time
            cuts[video.id.uuidString] = VideoCut(assetFileName: video.assetFileName, at: time)
        }
        guard !cuts.isEmpty else { return nil }

        let identity = VideoCelIdentity(
            celID: cel.id,
            canvas: vector.residencyID,
            vectorVersion: vector.documentVersion,
            suppressed: suppressed.map(\.uuidString).sorted(),
            maps: Dictionary(uniqueKeysWithValues: mappings.map { ($0.0.id, $0.1.encoded) }),
            inherited: container.map(\.encoded),
            cuts: cuts,
            canvasWidth: Int(canvasSize.width.rounded()),
            canvasHeight: Int(canvasSize.height.rounded()))

        let source = videoFrames
        return DerivedCelContent(identity: AnyHashable(identity)) { quality, resolution in
            var resolved: [VectorElement] = []
            for element in elements.withoutReference {
                guard case .video(var video) = element, let time = times[video.id] else {
                    resolved.append(element)
                    continue
                }
                switch source.read(assetURL: video.assetURL, at: time) {
                case .decoded(let decoded):
                    guard let image = decoded.makeImage() else { return nil }
                    video.displayFrame = UIImage(cgImage: image)
                case .missing: break
                case .unavailable: return nil
                }
                resolved.append(.video(video))
            }
            return VectorCanvas(size: canvasSize,
                                elements: Self.posed(resolved, through: mappings,
                                                     inheriting: container)).render(quality: quality, resolution: resolution)
        }
    }

    /// **What the live canvas shows for one cel at one frame** — see `LiveCelPreview` for why this
    /// decision is here rather than in the view that consumes it.
    ///
    /// **The derivation is asked first and the recipe only sorts out the nil case**, which is the
    /// inversion that fixes the defect. Asking `cel.interpolation != nil` first — what the view did
    /// — is a test for *one* of the two derivation sources, so the other one, a pose track, was
    /// never reached from the live canvas at all: `derivedCelContent` falls through to
    /// `posedCelContent` precisely when there is no recipe, and that branch had no live caller.
    ///
    /// The property that guard was protecting is kept in full, and asking the derivation first is
    /// what makes it cheap to keep: a cel that *has* a recipe and derives nothing goes to
    /// `.cleared`, never to the tint arm. Both `nil` arms of `derivedCelContent` are covered by one
    /// question about the recipe, asked once, after the answer that matters.
    ///
    /// Cheap on every pass by construction. The interpolation arm retains reference display lists
    /// rather than copying them, and the pose arm answers on one `transformTracks.isEmpty` for
    /// every cel of a document that was never keyframed — while a document that *was* pays one
    /// `poseMappings` and an identity, the display-list walk having moved inside the thunk where a
    /// memo hit skips it.
    ///
    /// **`inheriting` is §4.4's container pose**, and the live canvas has to pass it for the reason
    /// this function's own note gives about the recipe test: a layer moved *only* by a transformation
    /// layer above it has no derivation of its own, so a caller that omits the pose draws the resting
    /// ink at every frame of a move the composite and the export are both animating.
    func livePreview(forCel cel: Cel, atFrame frame: Int,
                     inheriting inherited: PoseMap? = nil) -> LiveCelPreview {
        if let derived = derivedCelContent(for: cel, atFrame: frame, inheriting: inherited,
                                           holding: liveEdit) {
            return .derived(derived)
        }
        return .cleared
    }

    // MARK: - Holds

    /// **`cel`'s recipe as the canvas shows it** — the one an interpolation drag holds for it, the
    /// stored one otherwise.
    func recipe(of cel: Cel, holding held: HeldInterpolation?) -> InterpolationRecipe? {
        guard let held, held.celID == cel.id else { return cel.interpolation }
        return held.recipe
    }

    /// **Lets the Timing slider's hold go** — after its lift has written it, or with nothing written
    /// (Undo or Redo pressed mid-drag, the selection-edit and effect-slider rule: a drag is not a step
    /// until it lifts).
    func endInterpolationHold() {
        guard liveEdit?.interpolation != nil else { return }
        endLiveEdit()
    }
}

/// Everything an in-between's pixels depend on, as one value `PixelOps`' flatten memo,
/// `LayerContentVersion` and the onion skin's own store can all key on.
///
/// **Everything the in-between's picture reads**, minted beside the render thunk from the same locals
/// (`derivedCelContent`) — VECTOR_INTERPOLATION fact 11's lesson: an input left out of the key shows a
/// stale frame forever with every version in sight looking right.
///
/// **Hashed by hand, only to skip the members that are `Equatable` but not `Hashable`** —
/// `SpacingCurve` and `Lattice`. Hashing may collide;
/// **equality** decides a cache hit, and the synthesized equality includes them all.
private struct VectorOwnerVersion: Hashable {
    let owner: UUID?
    let version: Int

    init(_ canvas: VectorCanvas?, version: Int? = nil) {
        owner = canvas?.residencyID
        self.version = version ?? canvas?.version ?? -1
    }
}

private struct InterpolatedCelIdentity: Hashable {
    let celID: UUID
    /// The *effective* `t` — a live scrub's override, not necessarily the one on the recipe.
    let t: CGFloat
    let mode: String
    let spacing: SpacingCurve
    /// Ids rather than count, so undo/redo of one edit is told apart from a different edit —
    /// `InterpolationPreviewKey`'s reasoning, and the bug that produced it.
    let localEditIDs: [UUID]
    /// *Which* cels are read: re-pointing a reference at another cel of the same version is a
    /// different picture.
    let references: [CelRef]
    /// **Each span at its keys' content** — the keys' cels with their vector identity and version: an
    /// edit to either key is a different picture (and a different span).
    let keys: [InbetweenCache.Key]
    /// Whether the spans had landed: the provisional picture (the nearer key, faded) and the frame are
    /// two pictures and must never share a cache entry.
    let ready: Bool
    /// Reprojection's lattice track, read only by `.reproject` until step 5 re-bases it; empty for
    /// Generate.
    let lattices: [Lattice]
    /// `.reproject` evaluates the cel's *own* display list. `PixelOps.RasterizeKey` carries this
    /// too, but this value has to stand alone — the onion skin's store keys on it at a size the
    /// shared memo never sees.
    let subjectVersion: VectorOwnerVersion
    let canvasWidth: Int
    let canvasHeight: Int

    func hash(into hasher: inout Hasher) {
        hasher.combine(celID)
        hasher.combine(t)
        hasher.combine(mode)
        hasher.combine(localEditIDs)
        hasher.combine(references)
        hasher.combine(keys)
        hasher.combine(ready)
        hasher.combine(subjectVersion)
        hasher.combine(canvasWidth)
        hasher.combine(canvasHeight)
    }
}
