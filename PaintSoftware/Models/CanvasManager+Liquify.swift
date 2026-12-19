import Accelerate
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
    let canvasSize: CGSize
    let placement: CelContentPlacement
    var gesture: LiquifyDeformation
    /// The gesture's dabs as the brush walk lays them, appended as the pen moves — the region it can change.
    let field: LiquifyField
    /// The live lane's map and picture over what was on screen at touch-down (LIQUIFY.md §3 rule 6); nil with no
    /// screen to bound it (a headless caller), when the gesture has the lift alone.
    let live: LiquifyLive?
    /// What the gesture moves, read from the cel. Nil while an earlier Liquify's lift computes: this gesture's source is
    /// that lift's pixels (owner, Dec 7), so it is read once that lift has landed (`CanvasManager.bindWaitingLiquify`).
    var source: Source?
    var samples = StrokeSamples(channels: .captured)
    var window: CGRect = .null
    var tick = 0

    /// The cel as the gesture found it: its tiers, its ink and the poses it is drawn through.
    struct Source {
        let vector: VectorCanvas?
        let renderSource: VectorCanvas.Frozen?
        let identity: CelContentIdentity
        let oldRaster: RasterLayerTexture
        let oldBaked: RasterSource?
        let pixelSnapshot: CelPixelSnapshot?
        let elementsBefore: [VectorElement]
        let rewriting: Set<UUID>
        let selectedIDs: Set<UUID>?
        let poses: [UUID: PoseMap]
        var drawing: InbetweenWarp?
    }

    /// Appends the walk's newest dabs (each with its site on the pen's path) and grows the window to what the
    /// gesture can now move.
    mutating func include(_ dabs: [(BrushStamper.BakedDab, CGPoint)]) {
        field.append(dabs)
        guard !field.bounds.isNull else { return }
        window = field.bounds.insetBy(dx: -1, dy: -1).integral.intersection(CGRect(origin: .zero, size: canvasSize))
    }

    /// **The cel's content over `live.region` at `live.scale`** — the touch-down picture every tick resamples, made on
    /// the live lane by the first tick (premultiplied RGBA8, `live.width`×`live.height`). Nil when the cel's pixels
    /// cannot be read now.
    func touchDownPicture(for live: LiquifyLive, from source: Source) -> [UInt8]? {
        let size = source.pixelSnapshot?.size ?? source.vector?.size ?? source.oldRaster.size
        let cel = CGRect(origin: .zero, size: size)
        let region = CGPath(rect: live.region, transform: nil)
        let reach = [placement.ink, placement.backing].reduce(CGRect.null) { reach, pose in
            reach.union((pose?.inverse?.mapped(region) ?? region).boundingBoxOfPath)
        }.intersection(cel)
        guard !reach.isNull, !reach.isEmpty else { return nil }
        if let input = source.drawing {
            guard let frame = input.frame() else { return nil }
            let elements = input.drawing(frame)
            let canvas = VectorCanvas(size: size, elements: elements)
            return draw(live, size: size, window: reach, backing: nil,
                        ink: .ordinary(source: canvas.freeze(quality: .full), elements: elements, rewriting: []))
        }
        // **The layer's own picture, when it stands and shows the ink as it is** (owner, Dec 7, Test1: Liquify "updates
        // about once every 2 s"): those are the pixels the host is showing, so the touch-down picture is them, cut to
        // the reach. Walking the ink again redrew every stroke on screen — 3,418 on his cel — before the first live
        // picture could be made (LIQUIFY.md §8.5). Nothing posed (a pose redraws its strokes elsewhere), no ink
        // placement (the memo is in ink space), no stream (a live reference is drawn in place, not from the memo).
        // The memo is repaired in place, so it must still be the same revision once drawn, or the walk runs after all.
        if source.poses.isEmpty, placement.ink == nil, !source.elementsBefore.contains(where: { $0.stream != nil }),
           let standing = source.renderSource?.standingPicture {
            // On every core, through the filter the host draws the same picture with (SCHEDULER.md rule 6): drawn on
            // one core through CoreGraphics this was 51–100 ms of the first live answer at the owner's fit, over R1's
            // 100 ms (playcheck's late `liquify picture`, LIQUIFY.md §8.6). The cut stays for a cel with pixels under
            // its ink and for a picture the filter cannot read.
            if source.pixelSnapshot == nil, let pixels = Self.filtered(standing, onto: live, size: size),
               LayerPicture.isCurrent(standing) {
                LiquifyTouchDownClock.route = "filter"
                return pixels
            }
            if let shown = Self.cut(standing, to: reach, of: size),
               let pixels = draw(live, size: size, window: shown.window, backing: source.pixelSnapshot,
                                 ink: .rendered(shown.image)),
               LayerPicture.isCurrent(standing) {
                LiquifyTouchDownClock.route = "cut"
                return pixels
            }
        }
        LiquifyTouchDownClock.route = !source.poses.isEmpty ? "walk-posed" : placement.ink != nil ? "walk-placed"
            : source.renderSource == nil ? "walk-nosource" : source.renderSource?.hasStandingPicture != true ? "walk-nomemo"
            : "walk-other"
        let ink = source.renderSource.map { frozen -> CelContentPicture.Ink in
            .ordinary(source: frozen, elements: CanvasManager.posed(source.elementsBefore, by: source.poses),
                      rewriting: Set(source.poses.keys))
        }
        return draw(live, size: size, window: reach, backing: source.pixelSnapshot, ink: ink)
    }

    /// `window` of the cel's content (`backing` under `ink`), into the live grid's pixels.
    private func draw(_ live: LiquifyLive, size: CGSize, window: CGRect, backing: CelPixelSnapshot?,
                      ink: CelContentPicture.Ink?) -> [UInt8]? {
        let cel = CGRect(origin: .zero, size: size)
        let picture = CelContentPicture(size: size, window: window, backing: backing, ink: ink)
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

    /// **`picture` (the whole cel, `size` points) onto the live grid** — premultiplied RGBA8, `live.width`×`live.height` —
    /// by `CanvasFilter.draw`: the picture's bytes read where they are, boxed to the level the grid's scale reaches and
    /// sampled bilinearly, in bands on every core, as the host draws it on screen. Drawn in the picture's own layout and
    /// turned to RGBA in place. Nil when the filter cannot take the picture (its layout, or no room for its boxes).
    static func filtered(_ picture: UIImage, onto live: LiquifyLive, size: CGSize) -> [UInt8]? {
        guard picture.size == size, picture.scale > 0, let image = picture.cgImage, let space = image.colorSpace else { return nil }
        let format = CanvasFilter.workingFormat(of: image)
        let order = CGBitmapInfo(rawValue: format).intersection(.byteOrderMask)
        let bgra = format & CGBitmapInfo.alphaInfoMask.rawValue == CGImageAlphaInfo.premultipliedFirst.rawValue
            && order == .byteOrder32Little
        let rgba = format & CGBitmapInfo.alphaInfoMask.rawValue == CGImageAlphaInfo.premultipliedLast.rawValue
            && (order == .byteOrder32Big || order == [])
        guard bgra || rgba else { return nil }
        let width = live.width, height = live.height, scale = picture.scale
        // A grid texel's corner to the picture's pixels: texel → canvas point → picture pixel.
        let toSource = CGAffineTransform(scaleX: 1 / live.scale, y: 1 / live.scale)
            .concatenating(CGAffineTransform(translationX: live.region.minX, y: live.region.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
        let level = CanvasFilter.level(sourcePixelsPerScreenPixel: scale / live.scale) ?? 0
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let cg = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                     space: space, bitmapInfo: format) else { return false }
            cg.translateBy(x: 0, y: CGFloat(height)); cg.scaleBy(x: 1, y: -1)
            guard CanvasFilter.draw(image, into: cg, width: width, height: height, toSource: toSource, level: level,
                                    over: false) else { return false }
            guard bgra else { return true }
            var buffer = vImage_Buffer(data: base, height: vImagePixelCount(height), width: vImagePixelCount(width),
                                       rowBytes: width * 4)
            return vImagePermuteChannels_ARGB8888(&buffer, &buffer, [2, 1, 0, 3], vImage_Flags(kvImageNoFlags))
                == kvImageNoError
        }
        return drawn ? pixels : nil
    }

    /// `picture` (the whole cel, `size` points) cut to `rect` on its own pixel grid — the piece, and the window it
    /// covers (`rect` grown to whole pixels). Nil when there is no picture, or it is not the cel's size. The piece
    /// reads the picture's bytes when it is drawn, not now.
    static func cut(_ picture: UIImage?, to rect: CGRect, of size: CGSize) -> (image: UIImage, window: CGRect)? {
        guard let picture, picture.size == size, let image = picture.cgImage, picture.scale > 0 else { return nil }
        let scale = picture.scale
        let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale,
                            height: rect.height * scale).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !pixels.isNull, !pixels.isEmpty, let part = image.cropping(to: pixels) else { return nil }
        let window = CGRect(x: pixels.minX / scale, y: pixels.minY / scale,
                            width: pixels.width / scale, height: pixels.height / scale)
        return (UIImage(cgImage: part, scale: scale, orientation: .up), window)
    }
}

/// **A Liquify stroke started while another's lift computes** (owner, Dec 7: allowed, its source the first one's
/// lifted pixels). Its pen is followed from touch-down (the dabs gather in its field, the ring shows); its source is
/// read when the lift ahead of it has landed, in the order the artist worked (`CanvasManager.liquifyEndWaiters`), and
/// its live picture starts then with every dab so far. `lifted` is the gesture as the pen left it, when the pen lifted
/// before that.
struct WaitingLiquify {
    var session: LiquifySession
    var source: LiquifySession.Source?
    var lifted: LiquifySession?
}

extension CanvasManager {
    /// The Liquify stroke held now, live or lifting.
    var heldLiquify: HeldLiquify? { liveEdit?.liquify }

    /// `screen` is what the artist sees at touch-down: the visible canvas rectangle (canvas points) and how many screen
    /// pixels a canvas point covers. It bounds the live lane (LIQUIFY.md §3 rule 6); without it the gesture has the
    /// lift alone. While another Liquify's lift computes the gesture starts at once and waits for its source
    /// (`WaitingLiquify`).
    func beginLiquify(layerID: UUID, profile: ToolProfile, size: CGFloat, seed: UInt64,
                      screen: (visible: CGRect, pixelsPerPoint: CGFloat)? = nil) -> LiquifySession? {
        let behindLift = heldLiquify?.lifting == true
        if behindLift { guard prepareCanvasEdit(strokeBehindLift: true) != nil else { return nil } }
        else { guard beginCanvasEdit() else { return nil } }
        guard let layer = layers.firstIndex(where: { $0.id == layerID }),
              let index = displayedCelIndex(inLayer: layer, atFrame: currentFrame),
              layers[layer].kind.holdsPixels else { return nil }
        let cel = layers[layer].cels[index]
        let constraint = selection.flatMap { selection -> CGPath? in
            guard selection.acts(onLayer: layerID, cel: cel.id), selection.isRegion else { return nil }
            return Self.layerSpacePath(selection.path, shownThrough: inkPose(forLayerID: layerID))
        }
        let gesture = LiquifyDeformation(brush: profile.preset, size: size, power: profile.opacity,
                                         mode: liquifyMode, seed: seed, samples: StrokeSamples(channels: .captured), selection: constraint)
        let placement = celContentPlacement(forLayerID: layerID)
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
        var session = LiquifySession(projectID: projectID, layerID: layerID, celID: cel.id,
                                     canvasSize: cel.vector?.size ?? cel.raster.size, placement: placement,
                                     gesture: gesture,
                                     field: LiquifyField(mode: gesture.mode, power: gesture.power, selection: constraint,
                                                         texture: gesture.brush.texture),
                                     live: live)
        guard behindLift else {
            guard let input = liquifySource(layerID: layerID, cel: cel, placement: placement) else {
                raise(.drawingSourceUnavailable)
                return nil
            }
            session.source = input
            return session
        }
        waitingLiquifies[gesture.id] = WaitingLiquify(session: session)
        landingsBehindLiquify += 1
        liquifyEndWaiters.append { [weak self] in self?.bindWaitingLiquify(gesture.id) }
        return session
    }

    /// What a Liquify on `cel` moves, read from the document now.
    private func liquifySource(layerID: UUID, cel: Cel, placement: CelContentPlacement) -> LiquifySession.Source? {
        if cel.interpolation != nil {
            guard let input = inbetweenWarp(layerID: layerID, cel: cel, placement: placement) else { return nil }
            return LiquifySession.Source(vector: cel.vector, renderSource: nil, identity: input.identity,
                oldRaster: cel.raster, oldBaked: cel.bakedImage, pixelSnapshot: nil, elementsBefore: [],
                rewriting: [], selectedIDs: nil, poses: [:], drawing: input)
        }
        let selected = selection?.objects.flatMap {
            $0.layerID == layerID && $0.celID == cel.id ? $0.elements : nil
        }
        let elements = cel.vector?.elements ?? []
        let ink = elements.filter {
            guard selected?.contains($0.id) ?? true else { return false }
            switch $0 { case .stroke, .fill: return true; case .image, .video, .stream, .text: return false }
        }
        let base = placement.ink ?? .identity
        let poses = celPoseMaps(elements, layerID: layerID, celID: cel.id, atFrame: currentFrame)
            .mapValues { pose in pose.concatenating(base.inverse ?? .identity) }
            .filter { !$0.value.isIdentity }
        return LiquifySession.Source(vector: cel.vector, renderSource: cel.vector?.freeze(quality: .full),
                                     identity: CelContentIdentity(cel), oldRaster: cel.raster, oldBaked: cel.bakedImage,
                                     pixelSnapshot: CelPixelSnapshot(cel: cel), elementsBefore: elements,
                                     rewriting: Set(ink.map(\.id)), selectedIDs: selected, poses: poses)
    }

    /// **A waiting Liquify's turn** — the lift ahead of it and everything drawn before it have landed. Its source is read
    /// from the cel now, its hold opens, and its live picture starts with every dab so far; a pen already lifted lifts
    /// it. Waits again behind a lift that started meanwhile; dropped, with the notice, if its cel can no longer take it.
    func bindWaitingLiquify(_ gesture: UUID) {
        landingsBehindLiquify -= 1
        guard var waiting = waitingLiquifies[gesture] else { return }
        if heldLiquify?.lifting == true {
            landingsBehindLiquify += 1
            liquifyEndWaiters.append { [weak self] in self?.bindWaitingLiquify(gesture) }
            return
        }
        let session = waiting.session
        guard heldLiquify == nil, session.projectID == projectID,
              let layer = layers.firstIndex(where: { $0.id == session.layerID }),
              let cel = layers[layer].cels.first(where: { $0.id == session.celID }),
              let source = liquifySource(layerID: session.layerID, cel: cel, placement: session.placement) else {
            waitingLiquifies.removeValue(forKey: gesture)
            raise(.drawingSourceUnavailable)
            if heldLiquify == nil { runLiquifyEndWaiters() }
            return
        }
        waiting.source = source
        waitingLiquifies[gesture] = waiting
        beginLiveEdit(.liquify(HeldLiquify(gesture: gesture, layerID: session.layerID, celID: session.celID)))
        if var lifted = waiting.lifted {
            waitingLiquifies.removeValue(forKey: gesture)
            lifted.source = source
            commitLiquify(lifted)
        } else {
            var live = session
            live.source = source
            requestLiquifyPicture(live)
        }
    }

    /// **One touch sample on main** (R0): the walk's new dabs are offered to the live lane and a tick is asked for —
    /// pointer work only. The tick takes every dab offered since the last (a late tick's dabs are coalesced into the
    /// next, none dropped), applies them to the screen-sized map and hands the finished picture to the host. A gesture
    /// still waiting for its source gathers its dabs and shows nothing more until it has one.
    func holdLiquify(_ session: inout LiquifySession) {
        if session.source == nil {
            guard let source = waitingLiquifies[session.gesture.id]?.source else { return }
            session.source = source
            waitingLiquifies.removeValue(forKey: session.gesture.id)
        }
        let prior = heldLiquify
        guard session.projectID == projectID, !session.window.isNull,
              prior?.gesture == session.gesture.id || (liveEdit == nil && session.tick == 0),
              prior?.lifting != true else { return }
        session.tick += 1
        if prior == nil {
            beginLiveEdit(.liquify(HeldLiquify(gesture: session.gesture.id, layerID: session.layerID, celID: session.celID)))
        }
        requestLiquifyPicture(session)
    }

    /// Offers the gesture's dabs to the live lane and asks for its next picture.
    private func requestLiquifyPicture(_ session: LiquifySession) {
        guard onHeldPictureMoved != nil, let live = session.live, let source = session.source else { return }
        live.offer(session.field)
        let snapshot = session
        let gesture = session.gesture.id
        MainActor.assumeIsolated {
            liquifyPictures.request { [weak self] in
                guard self?.heldLiquify?.gesture == gesture else { return nil }
                return {
                    if !live.isPrepared {
                        let started = CACurrentMediaTime()
                        let made = PlaybackTrace.span(.liquifyTouchDown, { snapshot.touchDownPicture(for: live, from: source) })
                        LiquifyTouchDownClock.record(Int(((CACurrentMediaTime() - started) * 1000).rounded()))
                        guard let picture = made,
                              live.prepare(picture: picture) else {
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
                    let tickStarted = CACurrentMediaTime(), firstTick = live.ticks == 0
                    var advanced = tickStarted
                    let ticked = PlaybackTrace.span(.liquifyTick) { () -> CGImage? in
                        guard let dirty = live.advance(), !dirty.isNull else { return nil }
                        advanced = CACurrentMediaTime()
                        return live.image()
                    }
                    if firstTick {
                        let ms = { (seconds: Double) in Int((seconds * 1000).rounded()) }
                        LiquifyTouchDownClock.firstTick = "\(ms(advanced - tickStarted))+\(ms(CACurrentMediaTime() - advanced))"
                    }
                    guard let image = ticked, let grant = live.grant else { return {} }
                    let frame = LiquifyFrame(gesture: gesture,
                        picture: CelContentPicture.RenderedWindow(image: UIImage(cgImage: image, scale: live.scale, orientation: .up),
                                                                  window: live.region,
                                                                  footprint: CGPath(rect: live.region, transform: nil),
                                                                  grant: grant),
                        placement: snapshot.placement, scale: live.scale)
                    let edit = LiveCelContentEdit(layerID: snapshot.layerID, celID: snapshot.celID,
                        vectorCanvas: source.vector, pixelSnapshot: source.pixelSnapshot,
                        window: live.region, rewriting: source.rewriting, elements: source.elementsBefore,
                        tick: live.ticks, liquify: frame)
                    return { [weak self] in
                        guard let self, var held = self.heldLiquify, held.gesture == gesture else { return }
                        guard self.projectID == snapshot.projectID, self.celIdentity(of: snapshot) == source.identity else {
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
    /// as one undo step; main packs the samples and asks. The host keeps the last live picture meanwhile (rule 10). A
    /// gesture still waiting for its source lifts when it has one (`bindWaitingLiquify`).
    func commitLiquify(_ session: LiquifySession) {
        var session = session
        if session.source == nil {
            if let source = waitingLiquifies[session.gesture.id]?.source {
                session.source = source
                waitingLiquifies.removeValue(forKey: session.gesture.id)
            } else {
                waitingLiquifies[session.gesture.id]?.lifted = session
                return
            }
        }
        guard let source = session.source, session.projectID == projectID, var held = heldLiquify,
              held.gesture == session.gesture.id, !held.lifting else { return }
        guard celIdentity(of: session) != nil else { endLiveEdit(); return }
        var gesture = session.gesture
        gesture.path = PackedSampleRun(session.samples, about: session.samples.positions.first ?? .zero, precise: true)
        let procedure = LiquifyProcedure(deformation: gesture, selectedIDs: source.selectedIDs, poses: source.poses,
                                         pixelSnapshot: source.pixelSnapshot, placement: session.placement)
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
                    if let input = source.drawing {
                        let correction = input.frame()?.correcting(input.recipe.correction,
                                                                    through: LiquifyField(gesture))
                        return { [weak self] in
                            guard let self, let held = self.heldLiquify, held.gesture == id,
                                  self.projectID == session.projectID else { return }
                            if let correction { self.landInbetweenWarp(correction, on: input, label: .liquify) }
                            self.endLiveEdit {
                                if let shown = held.shown { self.onLivePictureWillLand?(.liquify(shown)) }
                            }
                        }
                    }
                    let lift = procedure.lift(source.elementsBefore, oldRaster: source.oldRaster, cancel: cancel)
                    return { [weak self] in self?.landLiquify(lift, session, source) }
                }
            }
        }
    }

    /// **A Liquify stroke given up before its lift** (a second finger took the canvas): its own hold ends, or, still
    /// waiting for its source, it stops waiting. A lift ahead of it is never touched.
    func cancelLiquify(_ session: LiquifySession) {
        waitingLiquifies.removeValue(forKey: session.gesture.id)
        if heldLiquify?.gesture == session.gesture.id { endLiveEdit() } else if heldLiquify == nil { runLiquifyEndWaiters() }
    }

    /// **What waited behind a Liquify runs** (`whenLiquifyEnds`, `landAfterLiquify`, `bindWaitingLiquify`) — on the next
    /// turn of main, after whatever ended it has returned, in the order it was asked for.
    func runLiquifyEndWaiters() {
        guard !liquifyEndWaiters.isEmpty else { return }
        let waiters = liquifyEndWaiters
        liquifyEndWaiters = []
        DispatchQueue.main.async { waiters.forEach { $0() } }
    }

    /// **The lift's answer on main**: registered as one undo step if the cel is still the one the gesture began on,
    /// otherwise dropped — nothing canvas-sized is made here.
    private func landLiquify(_ lift: LiquifyProcedure.Lift, _ session: LiquifySession, _ source: LiquifySession.Source) {
        guard let held = heldLiquify, held.gesture == session.gesture.id, held.lifting else { return }
        guard projectID == session.projectID, celIdentity(of: session) == source.identity else {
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
            let vector = source.vector.flatMap { canvas -> CelVectorChange? in
                changed.isEmpty ? nil : CelVectorChange(canvas: canvas, before: source.elementsBefore,
                                                        after: elements, rewriting: changed)
            }
            registerUndoableCelChange(layerID: session.layerID, celID: session.celID,
                oldRaster: source.oldRaster, oldBaked: source.oldBaked,
                newRaster: pixels?.raster ?? source.oldRaster,
                newBaked: pixels == nil ? source.oldBaked : pixels?.baked,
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
        guard liquifyLiftPending else { return false }
        landingsBehindLiquify += 1
        liquifyEndWaiters.append { [weak self] in
            guard let self else { return }
            self.landingsBehindLiquify -= 1
            // A Liquify drawn before this stroke may have started its own lift by now (`bindWaitingLiquify`): this
            // stroke lands after that one too.
            if !self.landAfterLiquify(landing) { landing() }
        }
        return true
    }

    /// **An Undo pressed while a Liquify stroke is held takes it back, and the press is spent** — the fill's rule
    /// (`takeBackDrawingFill`): the stroke is the newest thing the artist did and is in no step yet, so the press must
    /// neither wait for its lift (rule 1) nor revert what came before it. True when it took one back. **With strokes or
    /// a second Liquify waiting behind the lift** (`landAfterLiquify`, `WaitingLiquify`) the newest thing is the last of
    /// those: the press waits behind them in the same queue — never on main — and undoes that one once it has landed
    /// (a Liquify still lifting then is taken back by this same rule).
    func takeBackLiquify() -> Bool {
        if landingsBehindLiquify > 0 {
            liquifyEndWaiters.append { [weak self] in self?.undo() }
            return true
        }
        guard let held = heldLiquify else { return false }
        held.liftCancel.cancel()
        endLiveEdit()
        refreshUndoRedoState()
        return true
    }

    /// **Whether a Liquify not yet landed will rewrite `celID`** — the held one's lift, or one waiting behind it. A stroke
    /// on that cel lands after it (owner, Dec 7); on any other cel only its undo step waits, to keep the artist's order.
    func liquifyWillRewrite(celID: UUID) -> Bool {
        if let held = heldLiquify, held.lifting, held.celID == celID { return true }
        return waitingLiquifies.values.contains { $0.session.celID == celID }
    }

    /// Whether a Liquify lift computes now, or a Liquify waits behind one: what is drawn now lands after them.
    var liquifyLiftPending: Bool { heldLiquify?.lifting == true || !waitingLiquifies.isEmpty }

    /// The ink of cel `celID` of `layerID` as the document holds it now — where a gesture that waited for a lift lands.
    func vectorCanvas(ofCel celID: UUID, inLayer layerID: UUID) -> VectorCanvas? {
        celIndices(forCel: celID, inLayer: layerID).flatMap { layers[$0.layer].cels[$0.cel].vector }
    }

    /// The identity of the cel `session` is on, as the document holds it now; nil when the cel is gone.
    private func celIdentity(of session: LiquifySession) -> CelContentIdentity? {
        guard let layer = layers.firstIndex(where: { $0.id == session.layerID }),
              let cel = layers[layer].cels.first(where: { $0.id == session.celID }) else { return nil }
        return CelContentIdentity(cel)
    }
}

/// **How long the last Liquify's touch-down picture took on its lane** (ms; -1 before one is made) — `lqshown:`'s third
/// part, so a test can tell the walk of the ink (LIQUIFY.md §8.5) from the cut of the layer's picture.
nonisolated enum LiquifyTouchDownClock {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var ms = -1
    nonisolated(unsafe) private static var path = "none"
    static var last: Int { lock.lock(); defer { lock.unlock() }; return ms }
    nonisolated(unsafe) private static var tick = "none"
    static func record(_ value: Int) { lock.lock(); ms = value; if value < 0 { path = "none"; tick = "none" }; lock.unlock() }
    /// The gesture's first tick on the lane, `advanceMs+imageMs` — the rest of the first live answer after its touch-down
    /// picture.
    static var firstTick: String {
        get { lock.lock(); defer { lock.unlock() }; return tick }
        set { lock.lock(); tick = newValue; lock.unlock() }
    }
    /// Which picture the last touch-down drew: `cut` (the layer's own), or `walk-<why>`.
    static var route: String {
        get { lock.lock(); defer { lock.unlock() }; return path }
        set { lock.lock(); path = newValue; lock.unlock() }
    }
}
