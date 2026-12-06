import CoreGraphics
import UIKit

/// **What a Liquify stroke holds** (`HeldEdit.liquify`): the gesture, the cel it is on and the last picture the live
/// lane finished. Nothing in it is computed on main: the picture is made on the live lane and the lift on its own.
struct HeldLiquify {
    let gesture: UUID
    let layerID: UUID
    let celID: UUID
    /// The last picture the live lane finished — what the host shows; nil until the first tick lands.
    var shown: LiveCelContentEdit?
    /// The pen has lifted and the full-resolution replay is computing (R1). A raster stroke started now is drawn at once
    /// and lands after it (`CanvasManager.landAfterLiquify`); Undo takes the gesture back, or waits behind those strokes;
    /// every other edit is refused until it lands (`CanvasManager.prepareCanvasEdit`).
    var lifting = false
    /// Set when the stroke is taken back or ended before its lift lands: the replay stops at its next tile.
    let liftCancel = CancelToken()
}

/// **One Liquify tick's picture, as the live lane left it** (LIQUIFY.md §5): the cel's whole content over the live
/// region, warped as pixels at the screen's resolution. `picture.window` is the region in canvas points and its image
/// is `scale` pixels a point, so it is screen-sized however large the canvas.
struct LiquifyFrame {
    let gesture: UUID
    let picture: CelContentPicture.RenderedWindow
    /// The placement the picture was made under; another placement has no picture.
    let placement: CelContentPlacement
    let scale: CGFloat
    /// The presenter's surface: the region in grid texels (`region` × `scale`), placed back by `1 / scale`.
    var surfaceWindow: CGRect {
        let image = picture.image
        return CGRect(x: picture.window.minX * scale, y: picture.window.minY * scale,
                      width: image.size.width * image.scale, height: image.size.height * image.scale)
    }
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
    /// The live lane's map and picture over what was on screen at touch-down (LIQUIFY.md §3 rule 6); nil with no
    /// screen to bound it (a headless caller), when the gesture has the lift alone.
    let live: LiquifyLive?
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

    /// **The cel's content over `live.region` at `live.scale`** — the touch-down picture every tick resamples, made on
    /// the live lane by the first tick (premultiplied RGBA8, `live.width`×`live.height`). Nil when the cel's pixels
    /// cannot be read now.
    func touchDownPicture(for live: LiquifyLive) -> [UInt8]? {
        let size = pixelSnapshot?.size ?? vector?.size ?? oldRaster.size
        let cel = CGRect(origin: .zero, size: size)
        let region = CGPath(rect: live.region, transform: nil)
        let reach = [placement.ink, placement.backing].reduce(CGRect.null) { reach, pose in
            reach.union((pose?.inverse?.mapped(region) ?? region).boundingBoxOfPath)
        }.intersection(cel)
        guard !reach.isNull, !reach.isEmpty else { return nil }
        let ink = renderSource.map { source -> CelContentPicture.Ink in
            .ordinary(source: source, elements: CanvasManager.posed(elementsBefore, by: poses), rewriting: Set(poses.keys))
        }
        let picture = CelContentPicture(size: size, window: reach, backing: pixelSnapshot, ink: ink)
        let width = live.width, height = live.height
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // UIKit's orientation, then canvas points to grid texels.
        cg.translateBy(x: 0, y: CGFloat(height)); cg.scaleBy(x: 1, y: -1)
        cg.scaleBy(x: live.scale, y: live.scale)
        cg.translateBy(x: -live.region.minX, y: -live.region.minY)
        UIGraphicsPushContext(cg)
        let drawn = picture.draw(into: cg, content: cel, placement: placement)
        UIGraphicsPopContext()
        guard drawn, let data = cg.data else { return nil }
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
    }
}

extension CanvasManager {
    /// The Liquify stroke held now, live or lifting.
    var heldLiquify: HeldLiquify? { liveEdit?.liquify }

    /// `screen` is what the artist sees at touch-down: the visible canvas rectangle (canvas points) and how many screen
    /// pixels a canvas point covers. It bounds the live lane (LIQUIFY.md §3 rule 6); without it the gesture has the
    /// lift alone.
    func beginLiquify(layerID: UUID, profile: ToolProfile, size: CGFloat, seed: UInt64,
                      screen: (visible: CGRect, pixelsPerPoint: CGFloat)? = nil) -> LiquifySession? {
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
        // The live region: the screen at touch-down, plus one brush of apron — a dab centred on screen reaches that far.
        let live = screen.flatMap { screen -> LiquifyLive? in
            guard let grid = LiquifyLive.grid(visible: screen.visible.insetBy(dx: -size, dy: -size),
                                              canvas: cel.raster.size, pixelsPerPoint: screen.pixelsPerPoint) else { return nil }
            // The live picture is in canvas space; the field is in the layer's ink space.
            let bridge: PoseMap?
            if let ink = placement.ink { guard let inverse = ink.inverse else { return nil }; bridge = inverse }
            else { bridge = nil }
            return LiquifyLive(region: grid.region, scale: grid.scale, bridge: bridge)
        }
        return LiquifySession(projectID: projectID, layerID: layerID, celID: cel.id, vector: cel.vector,
                              renderSource: cel.vector?.freeze(quality: .full),
                              sourceIdentity: CelContentIdentity(cel),
                              oldRaster: cel.raster, oldBaked: cel.bakedImage,
                              pixelSnapshot: CelPixelSnapshot(cel: cel),
                              elementsBefore: elements,
                              rewriting: Set(ink.map(\.id)), selectedIDs: selected, poses: poses, placement: placement,
                              gesture: gesture,
                              field: LiquifyField(mode: gesture.mode, power: gesture.power, selection: constraint,
                                                  texture: gesture.brush.texture),
                              live: live)
    }

    /// **One touch sample on main** (R0): the walk's new dabs are offered to the live lane and a tick is asked for —
    /// pointer work only. The tick takes every dab offered since the last (a late tick's dabs are coalesced into the
    /// next, none dropped), applies them to the screen-sized map and hands the finished picture to the host.
    func holdLiquify(_ session: inout LiquifySession) {
        let prior = heldLiquify
        guard session.projectID == projectID, !session.window.isNull,
              prior?.gesture == session.gesture.id || (liveEdit == nil && session.tick == 0),
              prior?.lifting != true else { return }
        session.tick += 1
        if prior == nil {
            beginLiveEdit(.liquify(HeldLiquify(gesture: session.gesture.id, layerID: session.layerID, celID: session.celID)))
        }
        guard onHeldPictureMoved != nil, let live = session.live else { return }
        live.offer(session.field)
        let snapshot = session
        let gesture = session.gesture.id
        MainActor.assumeIsolated {
            liquifyPictures.request { [weak self] in
                guard self?.heldLiquify?.gesture == gesture else { return nil }
                return {
                    if !live.isPrepared {
                        guard let picture = snapshot.touchDownPicture(for: live), live.prepare(picture: picture) else {
                            // Refused before any ink moved (SCHEDULER.md rule 5): say why and let the gesture go —
                            // memory when the live peak was refused, otherwise the cel could not be read.
                            let notice: CanvasNotice.Kind = live.wasRefused ? .liquifyNeedsMemory : .drawingSourceUnavailable
                            return { [weak self] in
                                guard let self, self.heldLiquify?.gesture == gesture else { return }
                                self.raise(notice)
                                self.endLiveEdit()
                            }
                        }
                    }
                    guard let dirty = live.advance(), !dirty.isNull, let image = live.image(),
                          let grant = live.grant else { return {} }
                    let frame = LiquifyFrame(gesture: gesture,
                        picture: CelContentPicture.RenderedWindow(image: UIImage(cgImage: image, scale: live.scale, orientation: .up),
                                                                  window: live.region,
                                                                  footprint: CGPath(rect: live.region, transform: nil),
                                                                  grant: grant),
                        placement: snapshot.placement, scale: live.scale)
                    let edit = LiveCelContentEdit(layerID: snapshot.layerID, celID: snapshot.celID,
                        vectorCanvas: snapshot.vector, pixelSnapshot: snapshot.pixelSnapshot,
                        window: live.region, rewriting: snapshot.rewriting, elements: snapshot.elementsBefore,
                        tick: live.ticks, liquify: frame)
                    return { [weak self] in
                        guard let self, var held = self.heldLiquify, held.gesture == gesture else { return }
                        guard self.projectID == snapshot.projectID, self.celIdentity(of: snapshot) == snapshot.sourceIdentity else {
                            self.endLiveEdit()
                            return
                        }
                        held.shown = edit
                        self.holdLiveEdit(.liquify(held))
                    }
                }
            }
        }
    }

    /// **The lift** (LIQUIFY.md §5): the gesture is replayed once at full resolution on the lift's lane (R1) and lands
    /// as one undo step; main packs the samples and asks. The host keeps the last live picture meanwhile (rule 10).
    func commitLiquify(_ session: LiquifySession) {
        guard session.projectID == projectID, var held = heldLiquify, held.gesture == session.gesture.id,
              !held.lifting else { return }
        guard celIdentity(of: session) != nil else { endLiveEdit(); return }
        var gesture = session.gesture
        gesture.path = PackedSampleRun(session.samples, about: session.samples.positions.first ?? .zero, precise: true)
        let procedure = LiquifyProcedure(deformation: gesture, selectedIDs: session.selectedIDs, poses: session.poses,
                                         pixelSnapshot: session.pixelSnapshot, placement: session.placement)
        held.lifting = true
        liveEdit = .liquify(held)
        let id = gesture.id, cancel = held.liftCancel
        MainActor.assumeIsolated {
            liquifyLift.request { [weak self] in
                guard self?.heldLiquify?.gesture == id else { return nil }
                return {
                    #if targetEnvironment(simulator)
                    // UI tests only (`-uiTestHoldLiquifyLift <seconds>`): the lift waits on its own lane, so a test can
                    // switch tools and draw while it computes, as an artist does on a large canvas.
                    let hold = UserDefaults.standard.double(forKey: "uiTestHoldLiquifyLift")
                    if hold > 0 { Thread.sleep(forTimeInterval: hold) }
                    #endif
                    let lift = procedure.lift(session.elementsBefore, oldRaster: session.oldRaster,
                                              holdsInk: session.vector != nil, cancel: cancel)
                    return { [weak self] in self?.landLiquify(lift, session) }
                }
            }
        }
    }

    /// **The lift's answer on main**: registered as one undo step if the cel is still the one the gesture began on,
    /// otherwise dropped — nothing canvas-sized is made here.
    private func landLiquify(_ lift: LiquifyProcedure.Lift, _ session: LiquifySession) {
        guard let held = heldLiquify, held.gesture == session.gesture.id, held.lifting else { return }
        guard projectID == session.projectID, celIdentity(of: session) == session.sourceIdentity else {
            endLiveEdit(); return
        }
        switch lift {
        case .failed:
            raise(.drawingSourceUnavailable)
            endLiveEdit()
        case .refused:
            raise(.liquifyNeedsMemory)
            endLiveEdit()
        case .unchanged, .cancelled:
            endLiveEdit()
        case .write(let pixels, let elements, let changed):
            let vector = session.vector.flatMap { canvas -> CelVectorChange? in
                changed.isEmpty ? nil : CelVectorChange(canvas: canvas, before: session.elementsBefore,
                                                        after: elements, rewriting: changed)
            }
            registerUndoableCelChange(layerID: session.layerID, celID: session.celID,
                oldRaster: session.oldRaster, oldBaked: session.oldBaked,
                newRaster: pixels?.raster ?? session.oldRaster,
                newBaked: pixels == nil ? session.oldBaked : pixels?.baked,
                vector: vector, label: .liquify)
            endLiveEdit { if let shown = held.shown { onLivePictureWillLand?(.liquify(shown)) } }
        }
    }

    /// **Runs `body` once the held Liquify stroke has ended** — its lift landed, failed or was dropped, it was taken
    /// back, or it was cancelled — on main, after the ending has returned; answers false and runs nothing when no
    /// Liquify stroke is held. The stroke holds its cel only for the lift's moment (LIQUIFY.md §8.2), so a save asked
    /// for meanwhile waits here instead of being refused: a refused save leans on the autosave timer, which may never
    /// fire before the app leaving the foreground is suspended, and every unsaved edit would wait on it.
    @discardableResult
    func whenLiquifyEnds(_ body: @escaping () -> Void) -> Bool {
        guard heldLiquify != nil else { return false }
        liquifyEndWaiters.append(body)
        return true
    }

    /// **A stroke drawn while the Liquify lift computes lands after it** (owner, Dec 6: drawn at once, never refused).
    /// `landing` writes the stroke and registers its undo step; it runs on main once the Liquify has ended — after the
    /// Liquify's own step when the lift lands, so Undo takes the stroke first and the Liquify next — in the order the
    /// strokes were drawn. Main never waits: the stroke stays on screen meanwhile (the caller holds its picture). False,
    /// and nothing queued, when no lift is computing: the stroke lands now.
    func landAfterLiquify(_ landing: @escaping () -> Void) -> Bool {
        guard heldLiquify?.lifting == true else { return false }
        landingsBehindLiquify += 1
        liquifyEndWaiters.append { [weak self] in
            self?.landingsBehindLiquify -= 1
            landing()
        }
        return true
    }

    /// **An Undo pressed while a Liquify stroke is held takes it back, and the press is spent** — the fill's rule
    /// (`takeBackDrawingFill`): the stroke is the newest thing the artist did and is in no step yet, so the press must
    /// neither wait for its lift (rule 1) nor revert what came before it. True when it took one back. **With strokes
    /// waiting to land after the lift** (`landAfterLiquify`) the newest thing is the last of those: the press waits
    /// behind them in the same queue — never on main — and undoes that stroke once it has landed.
    func takeBackLiquify() -> Bool {
        guard let held = heldLiquify else { return false }
        if landingsBehindLiquify > 0 {
            liquifyEndWaiters.append { [weak self] in self?.undo() }
            return true
        }
        held.liftCancel.cancel()
        endLiveEdit()
        refreshUndoRedoState()
        return true
    }

    /// The identity of the cel `session` is on, as the document holds it now; nil when the cel is gone.
    private func celIdentity(of session: LiquifySession) -> CelContentIdentity? {
        guard let layer = layers.firstIndex(where: { $0.id == session.layerID }),
              let cel = layers[layer].cels.first(where: { $0.id == session.celID }) else { return nil }
        return CelContentIdentity(cel)
    }
}
