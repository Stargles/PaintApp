import CoreGraphics
import UIKit

/// A drag keeps its latest requested tick for the lift and its latest prepared picture for display.
struct HeldLiquify {
    let requested: LiveCelContentEdit
    let shown: LiveCelContentEdit?
}

/// One brush displacement gesture. The immutable starting display list is kept separately from the held
/// definition, so every preview and the final commit start from the same ink.
struct LiquifySession {
    let projectID: UUID
    let layerID: UUID
    let celID: UUID
    let vector: VectorCanvas?
    let renderSource: VectorCanvas.Frozen?
    let sourceIdentity: CelContentIdentity
    let oldRaster: RasterLayerTexture
    let oldBaked: RasterSource?
    let pixelSnapshot: CelPixelSnapshot?
    let elementsBefore: [VectorElement]
    let rewriting: Set<UUID>
    let selectedIDs: Set<UUID>?
    let poses: [UUID: PoseMap]
    let placement: CelContentPlacement
    var gesture: LiquifyDeformation
    /// The gesture's dabs as the brush walk lays them, appended as the pen moves — the region it can change.
    let field: LiquifyField
    var samples = StrokeSamples(channels: .captured)
    var window: CGRect = .null
    var tick = 0
    /// Appends the walk's newest dabs (each with its site on the pen's path) and grows the window to what the
    /// gesture can now move.
    mutating func include(_ dabs: [(BrushStamper.BakedDab, CGPoint)], canvasSize: CGSize) {
        field.append(dabs)
        guard !field.bounds.isNull else { return }
        window = field.bounds.insetBy(dx: -1, dy: -1).integral.intersection(CGRect(origin: .zero, size: canvasSize))
    }
}

extension CanvasManager {
    @discardableResult
    func settlePendingLiquifyProcedure() -> Bool {
        guard let edit = requestedLiquifyEdit, let procedure = edit.procedure else { return true }
        return procedure.settlePending(edit.elements)
    }

    func beginLiquify(layerID: UUID, profile: ToolProfile, size: CGFloat, seed: UInt64) -> LiquifySession? {
        guard beginCanvasEdit() else { return nil }
        guard let layer = layers.firstIndex(where: { $0.id == layerID }),
              let index = displayedCelIndex(inLayer: layer, atFrame: currentFrame),
              layers[layer].kind.holdsPixels else { return nil }
        let cel = layers[layer].cels[index]
        // Owner, Dec 4 (LIQUIFY.md §1): never on an interpolated in-between — liquify the keyframes instead.
        guard cel.interpolation == nil else { raise(.cannotLiquifyDerivedFrame); return nil }
        let selected = selection?.objects.flatMap {
            $0.layerID == layerID && $0.celID == cel.id ? $0.elements : nil
        }
        let elements = cel.vector?.elements ?? []
        let ink = elements.filter {
            guard selected?.contains($0.id) ?? true else { return false }
            switch $0 { case .stroke, .fill: return true; case .image, .video, .stream, .text: return false }
        }
        let constraint = selection.flatMap { selection -> CGPath? in
            guard selection.acts(onLayer: layerID, cel: cel.id), selection.isRegion else { return nil }
            return Self.layerSpacePath(selection.path, shownThrough: inkPose(forLayerID: layerID))
        }
        let gesture = LiquifyDeformation(brush: profile.preset, size: size, power: profile.opacity,
                                         mode: liquifyMode, seed: seed, samples: StrokeSamples(channels: .captured), selection: constraint)
        let placement = celContentPlacement(forLayerID: layerID)
        let base = placement.ink ?? .identity
        let poses = celPoseMaps(elements, layerID: layerID, celID: cel.id, atFrame: currentFrame)
            .mapValues { pose in pose.concatenating(base.inverse ?? .identity) }
            .filter { !$0.value.isIdentity }
        return LiquifySession(projectID: projectID, layerID: layerID, celID: cel.id, vector: cel.vector,
                              renderSource: cel.vector?.freeze(quality: .full),
                              sourceIdentity: CelContentIdentity(cel),
                              oldRaster: cel.raster, oldBaked: cel.bakedImage,
                              pixelSnapshot: CelPixelSnapshot(cel: cel),
                              elementsBefore: elements,
                              rewriting: Set(ink.map(\.id)), selectedIDs: selected, poses: poses, placement: placement,
                              gesture: gesture,
                              field: LiquifyField(mode: gesture.mode, power: gesture.power, selection: constraint,
                                                  texture: gesture.brush.texture))
    }

    func holdLiquify(_ session: inout LiquifySession) {
        let prior = liveEdit?.liquify
        guard session.projectID == projectID, !session.window.isNull,
              prior?.requested.procedure?.deformation.id == session.gesture.id
                || (liveEdit == nil && session.tick == 0) else { return }
        session.gesture.path = PackedSampleRun(session.samples, about: session.samples.positions.first ?? .zero, precise: true)
        if let existing = prior?.requested, existing.window == session.window,
           existing.procedure?.deformation == session.gesture { return }
        session.tick += 1
        let procedure = LiquifyProcedure(deformation: session.gesture,
            selectedIDs: session.selectedIDs, poses: session.poses,
            pixelSnapshot: session.pixelSnapshot, window: session.window,
            canvasSize: session.oldRaster.size, renderSource: session.renderSource, placement: session.placement)
        let edit = LiveCelContentEdit(layerID: session.layerID, celID: session.celID,
            vectorCanvas: session.vector, pixelSnapshot: session.pixelSnapshot,
            window: session.window, rewriting: session.rewriting, elements: session.elementsBefore,
            tick: session.tick, procedure: procedure)
        // The opening hold identifies the host before any picture is ready. Subsequent samples
        // only replace the waiting request. Each finished picture can show while a newer one
        // is in flight, so a continuous drag cannot starve the canvas of completed pictures.
        let held = HeldEdit.liquify(HeldLiquify(requested: edit, shown: prior?.shown))
        if liveEdit == nil { beginLiveEdit(held) }
        else { liveEdit = held }
        guard onHeldPictureMoved != nil else { return }
        let project = session.projectID
        let sourceIdentity = session.sourceIdentity
        MainActor.assumeIsolated {
            liquifyPictures.request { [weak self] in
                guard self?.requestedLiquifyEdit?.procedure === procedure else { return nil }
                return {
                    _ = procedure.resolve(edit.elements)
                    return { [weak self] in
                        guard let self, let requested = self.requestedLiquifyEdit,
                              requested.procedure?.deformation.id == procedure.deformation.id else { return }
                        guard self.projectID == project,
                              let layer = self.layers.firstIndex(where: { $0.id == edit.layerID }),
                              let cel = self.layers[layer].cels.first(where: { $0.id == edit.celID }),
                              CelContentIdentity(cel) == sourceIdentity else {
                            self.endLiveEdit()
                            return
                        }
                        if procedure.hasFailed { procedure.didReject(); return }
                        self.holdLiveEdit(.liquify(HeldLiquify(requested: requested, shown: edit)))
                    }
                }
            }
        }
    }

    func commitLiquify(_ session: LiquifySession) {
        guard session.projectID == projectID, let held = requestedLiquifyEdit, let procedure = held.procedure,
              procedure.deformation.id == session.gesture.id else { return }
        guard procedure.deformation == session.gesture,
              layers.contains(where: { $0.id == session.layerID && $0.cels.contains(where: { $0.id == session.celID }) })
        else { endLiveEdit(); return }
        procedure.finishWhenPresented { [weak self, weak procedure] resolved, staging in
            guard let self, let procedure,
                  self.projectID == session.projectID,
                  let held = self.requestedLiquifyEdit, held.procedure === procedure,
                  let layer = self.layers.firstIndex(where: { $0.id == session.layerID }),
                  let index = self.layers[layer].cels.firstIndex(where: { $0.id == session.celID }) else { return nil }
            let current = self.layers[layer].cels[index]
            guard CelContentIdentity(current) == session.sourceIdentity else {
                return { [weak self] in
                    if self?.requestedLiquifyEdit?.procedure === procedure { self?.endLiveEdit() }
                }
            }
            guard !resolved.failed else {
                return { [weak self] in
                    guard self?.requestedLiquifyEdit?.procedure === procedure else { return }
                    self?.raise(.drawingSourceUnavailable)
                    self?.endLiveEdit()
                }
            }
            let pixelsChanged = resolved.pixels?.changed == true
            guard pixelsChanged || !resolved.changed.isEmpty else {
                return { [weak self] in
                    if self?.requestedLiquifyEdit?.procedure === procedure { self?.endLiveEdit() }
                }
            }
            var cel = staging[session.celID] ?? current
            var raster = cel.raster
            var baked = cel.bakedImage
            if pixelsChanged, let snapshot = session.pixelSnapshot, let patch = resolved.pixels {
                guard let source = snapshot.committing(patch) else {
                    self.raise(.drawingSourceUnavailable); return nil
                }
                if session.vector != nil {
                    raster = RasterLayerTexture(size: session.oldRaster.size, residency: session.oldRaster.residency)
                    baked = source
                } else {
                    raster = RasterLayerTexture(size: session.oldRaster.size, source: source,
                        strokeCount: max(session.oldRaster.strokeCount, 1))
                    baked = nil
                }
            }
            let vector = session.vector.flatMap { canvas -> CelVectorChange? in
                guard !resolved.changed.isEmpty else { return nil }
                return CelVectorChange(canvas: canvas, before: session.elementsBefore,
                                       after: resolved.elements, rewriting: resolved.changed)
            }
            cel.raster = raster
            cel.bakedImage = baked
            if let vector {
                let prepared = vector.canvas.makeCopy()
                prepared.restoreElements(vector.delta.applied(.redo, to: session.elementsBefore),
                                         changedInk: nil, rewriting: vector.rewriting)
                cel.vector = prepared
            }
            staging[session.celID] = cel
            return { [weak self] in
                guard let self,
                      self.projectID == session.projectID,
                      self.requestedLiquifyEdit?.procedure === procedure,
                      let layer = self.layers.firstIndex(where: { $0.id == session.layerID }),
                      let at = self.layers[layer].cels.firstIndex(where: { $0.id == session.celID }),
                      CelContentIdentity(self.layers[layer].cels[at]) == session.sourceIdentity else { return }
                self.registerUndoableCelChange(layerID: session.layerID, celID: session.celID,
                    oldRaster: session.oldRaster, oldBaked: session.oldBaked, newRaster: raster, newBaked: baked,
                    vector: vector, label: .liquify)
                self.endLiveEdit { self.onLivePictureWillLand?(.liquify(held)) }
            }
        }
        // Normal lift waits for the matching picture. Explicit mutation boundaries and headless
        // callers settle this same producer before their own document write.
        if onHeldPictureMoved == nil { settlePendingLiquifyProcedure() }
    }
}
