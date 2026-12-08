import Combine
import CoreGraphics
import Foundation

/// The canvas window on screen and its pixels per canvas point (`CanvasManager.scene3DViewport`).
struct Scene3DViewport: Equatable {
    var window: CGRect
    var pixelsPerPoint: CGFloat
}

/// **The 3D layer, Live** — FIGURE_3D.md §4.1's second state and §5.4–§5.6: a Select tap on a figure wakes one
/// `Scene3DSession`; one finger orbits its free view, two fingers pan and pinch it; Camera View and Camera to View;
/// and the six leave triggers, each of which settles, leaves the image behind and returns the session's grant.
///
/// **Main writes numbers only** (§4.5): every pick and render runs on a latest-wins lane at R1, and its landing
/// swaps a finished picture in (SCHEDULER rules 1, 2, 4, 10).
extension CanvasManager {

    // MARK: - Entering

    /// **A tap with the Select panel open on a 3D layer** (§5.6): on a figure selects it, waking the engine. While a
    /// figure is selected a tap away from a dot lets the tapped joint go and **never leaves** (owner, Dec 7: *"tapping
    /// the screen must not exit the 3D session — Done does that"*). The pick is the engine's ray-cast, off main.
    func scene3DTapped(at point: CGPoint) {
        if scene3DSession != nil { return selectScene3DJoint(nil) }
        scene3DTapTrail.taps += 1
        guard let index = scene3DActiveLayerIndex, isLayerEffectivelyVisible(index),
              let scene = layers[index].layerScene3D?.resolved(atFrame: currentFrame), let canvas = scene3DCanvas else {
            scene3DTapTrail.last = "invisible"
            return
        }
        let layerID = layers[index].id, frame = currentFrame, budget = scene3DBudget
        let bytes = Scene3DLiveEngine.sessionBytes(displayPixels: scene3DDisplayPixels)
        MainActor.assumeIsolated {
            scene3DPickLane.request {
                return {
                    // The session's grant, admitted as R1 before anything is built (§4.2, rule 5).
                    let grant = budget.admit(bytes, as: .answer)
                    // The orbit's hold is read on main at its first begin and end: pay that first read here.
                    LiveEditState.warmMirror(of: .scene3D(HeldScene3D(layerID: layerID, gesture: .orbit)))
                    let engine = Scene3DLiveEngine()
                    let hit = grant == nil ? nil
                        : (try? engine.pick(scene, camera: scene.camera, frame: frame, canvas: canvas, at: point)) ?? nil
                    return { [weak self] in
                        guard let self else { grant?.release(); return }
                        guard let grant, let hit, self.scene3DSession == nil, self.scene3DSelectPanelIsOpen,
                              let now = self.scene3DActiveLayerIndex, self.layers[now].id == layerID,
                              let shot = self.scene3DAtPlayhead(layerID: layerID)?.camera else {
                            self.scene3DTapTrail.last = grant == nil ? "nogrant" : hit == nil ? "miss"
                                : !self.scene3DSelectPanelIsOpen ? "closed" : "moved"
                            grant?.release()
                            return
                        }
                        self.scene3DTapTrail.last = "live"
                        self.scene3DSession = Scene3DSession(
                            editor: Scene3DEditor(layerID: layerID, figure: hit, freeView: shot),
                            engine: engine, grant: grant)
                        self.publishScene3DSelection()
                        self.requestScene3DPicture()
                    }
                }
            }
        }
    }

    // MARK: - One finger: orbit

    func beginScene3DOrbit() {
        guard let session = scene3DSession else { return }
        session.gestureBase = (session.editor.freeView, 1, 0)
        beginLiveEdit(.scene3D(HeldScene3D(layerID: session.layerID, gesture: .orbit)))
    }

    /// The finger travelled `screen` points since the last call.
    func orbitScene3D(by screen: CGVector) {
        guard let session = scene3DSession else { return }
        moveScene3DFreeView(to: Scene3DFreeView.orbited(session.editor.freeView, by: screen))
    }

    func endScene3DOrbit() { endScene3DGesture() }

    // MARK: - Two fingers: pan, pinch and roll (`CanvasTouchCore`'s 3D navigation target)

    func beginScene3DNavigation(scale: CGFloat = 1, turn: CGFloat = 0) {
        guard let session = scene3DSession else { return }
        session.gestureBase = (session.editor.freeView, scale, turn)
        beginLiveEdit(.scene3D(HeldScene3D(layerID: session.layerID, gesture: .navigate)))
    }

    /// A finger joined or left: what follows is measured from here, as the canvas's own navigation does.
    func rebaseScene3DNavigation(scale: CGFloat, turn: CGFloat) {
        guard let session = scene3DSession else { return }
        session.gestureBase = (session.editor.freeView, scale, turn)
    }

    /// The pair's centroid moved `pan` canvas points since the base, where it was `centroid`; its spread is `scale`
    /// and its turn `turn` radians, clockwise on the glass (both the whole gesture's so far).
    func navigateScene3D(pan: CGVector, scale: CGFloat, turn: CGFloat, around centroid: CGPoint) {
        guard let session = scene3DSession, let base = session.gestureBase,
              let canvas = scene3DCanvas, let shot = scene3DShot else { return }
        moveScene3DFreeView(to: Scene3DFreeView.navigated(base.view, pan: pan, scale: scale / max(base.scale, 0.01),
                                                          turn: turn - base.turn, around: centroid, canvas: canvas,
                                                          shot: shot))
    }

    func endScene3DNavigation() { endScene3DGesture() }

    // MARK: - The left rail (owner, Dec 7)

    /// The dolly-zoom control went down: the free view then is the base its travel is measured from.
    func beginScene3DDollyZoom() {
        guard let session = scene3DSession, session.editor.freeView.projection == .perspective else { return }
        session.gestureBase = (session.editor.freeView, 1, 0)
        beginLiveEdit(.scene3D(HeldScene3D(layerID: session.layerID, gesture: .navigate)))
    }

    /// The finger is `dy` screen points below where it went down (negative is up): lens and distance together.
    func dollyZoomScene3D(by dy: CGFloat) {
        guard let session = scene3DSession, let base = session.gestureBase else { return }
        moveScene3DFreeView(to: Scene3DFreeView.dollyZoomed(base.view, by: dy), publishing: false)
    }

    /// The control lifted: the rail's lens caption takes the new number.
    func endScene3DDollyZoom() {
        endScene3DGesture()
        publishScene3DSelection()
    }

    /// **Infinite focal length** (owner, Dec 7): the free view orthographic, or back to its lens.
    func toggleScene3DOrthographic() {
        guard let session = scene3DSession else { return }
        moveScene3DFreeView(to: Scene3DFreeView.togglingOrthographic(session.editor.freeView))
    }

    /// **A cardinal view** (owner, Dec 7): the free view looks at its pivot from `side`.
    func scene3DLook(from side: Scene3DFreeView.Cardinal) {
        guard let session = scene3DSession else { return }
        moveScene3DFreeView(to: Scene3DFreeView.looking(session.editor.freeView, from: side))
    }

    // MARK: - The bar

    /// **Camera View** (§5.4): the free view snaps back to the shot.
    func scene3DCameraView() {
        guard let shot = scene3DShot else { return }
        moveScene3DFreeView(to: shot)
    }

    /// **Camera to View** (§5.4): the shot becomes the free view — an edit to the document, one undo step.
    func scene3DCameraToView() {
        guard let session = scene3DSession, var shown = scene3DAtPlayhead(layerID: session.layerID),
              shown.camera != session.editor.freeView else { return }
        shown.camera = session.editor.freeView
        // Keyed per §6 when the camera is animated: only the numbers the view changed.
        writeScene3D(shown, layerID: session.layerID, label: .scene3DCameraToView)
        publishScene3DSelection()
    }

    // MARK: - Leaving

    /// **One of the six triggers** (§4.1). Settle — a held gesture lands, the free view is dropped; leave the image
    /// behind — the shot's picture, rendered at R1 if the table lacks it, with the live picture kept on screen
    /// until it lands only where that picture *is* the shot; offload — the lane is cancelled and the grant
    /// returned now. Nothing without a session.
    func leaveScene3D(_ trigger: Scene3DLeave) {
        guard let session = scene3DSession else { return }
        ActionRecorder.ifRecording { $0.model("scene3D.leave", trigger.rawValue) }
        // Settle (§4.1): a pose under the finger lands as the artist last saw it — one undo step.
        settleScene3DPose(session)
        if case .scene3D? = liveEdit { endLiveEdit() }
        let lookingAround = scene3DShot.map { $0 != session.editor.freeView } ?? true
        MainActor.assumeIsolated { session.lane.cancel() }
        session.grant.release()
        scene3DSession = nil
        scene3DSelection = nil
        let index = layers.firstIndex { $0.id == session.layerID }
        let request = index.flatMap { scene3DRequest(forLayerAt: $0, atFrame: currentFrame) }
        guard !lookingAround, let request, scene3DPictures.storedPicture(for: request.numbers) == nil else {
            setScene3DShown(nil)
            return
        }
        let pictures = scene3DPictures
        MainActor.assumeIsolated {
            scene3DLeaveLane.request {
                return {
                    _ = pictures.picture(for: request) {
                        try Scene3DRenderJob.run(request, checkpoint: { try JobContext.current?.checkpoint() })
                    }
                    return { [weak self] in
                        guard let self, self.scene3DSession == nil else { return }
                        self.setScene3DShown(nil)
                    }
                }
            }
        }
    }

    /// The Select panel opened or closed (`DrawingView`'s `activePanel`): closing it puts a figure down.
    func selectPanelChanged(isOpen: Bool) {
        scene3DSelectPanelIsOpen = isOpen
        if !isOpen { leaveScene3D(.selectPanelClosed) }
    }

    /// An undo or redo may have moved the shot under a selected figure: the badge and the dashed frame follow it.
    func scene3DShotMayHaveChanged() {
        guard scene3DSession != nil else { return }
        publishScene3DSelection()
        requestScene3DPicture()
    }

    // MARK: - Private

    /// The active layer's index when it is a 3D layer.
    private var scene3DActiveLayerIndex: Int? {
        layers.indices.contains(currentLayerIndex) && layers[currentLayerIndex].kind == .scene3D
            ? currentLayerIndex : nil
    }

    private var scene3DCanvas: Engine3D.CanvasSize? {
        canvasSize.map { Engine3D.CanvasSize(width: Float($0.width), height: Float($0.height)) }
    }

    /// The selected layer's shot camera, as the document holds it now.
    var scene3DShot: Engine3D.Camera? {
        guard let session = scene3DSession else { return nil }
        return scene3DAtPlayhead(layerID: session.layerID)?.camera
    }

    /// What the live picture covers: the window on screen, or the whole canvas; never beyond the knob's scale.
    private var scene3DLiveViewport: Scene3DViewport? {
        guard let canvasSize else { return nil }
        let whole = CGRect(origin: .zero, size: canvasSize)
        let knob = CGFloat(renderResolution.scale)
        guard let shown = scene3DViewport else { return Scene3DViewport(window: whole, pixelsPerPoint: min(1, knob)) }
        let window = shown.window.intersection(whole).integral.intersection(whole)
        guard !window.isEmpty else { return nil }
        return Scene3DViewport(window: window, pixelsPerPoint: min(max(shown.pixelsPerPoint, 0.01), knob))
    }

    private var scene3DDisplayPixels: Int {
        guard let viewport = scene3DLiveViewport else { return 0 }
        let ppp = viewport.pixelsPerPoint
        return Int(viewport.window.width * ppp) * Int(viewport.window.height * ppp)
    }

    /// The free view moves to `view` and the lane draws it. `publishing` false leaves the bar and rail as they are
    /// until the gesture's end (a dolly zoom's lens changes every tick).
    private func moveScene3DFreeView(to view: Engine3D.Camera, publishing: Bool = true) {
        guard let session = scene3DSession, session.editor.freeView != view else { return }
        session.editor.freeView = view
        if publishing { publishScene3DSelection() }
        requestScene3DPicture()
    }

    private func endScene3DGesture() {
        guard let session = scene3DSession else { return }
        session.gestureBase = nil
        if case .scene3D? = liveEdit { endLiveEdit() }
    }

    /// The bar's and the badge's state, written only when it differs (an orbit's and a dot drag's frames publish
    /// nothing; a slider's do, as its value is the bar's).
    func publishScene3DSelection() {
        let next = scene3DSession.map { session -> Scene3DSelection in
            let scene = scene3DAtPlayhead(layerID: session.layerID)
            let number = (scene?.figures.firstIndex { $0.id == session.editor.figure } ?? 0) + 1
            var figure = scene?.figures.first { $0.id == session.editor.figure }
            if case .figure(let held)? = session.held { figure = held }
            let joint = figure.flatMap { figure in session.editor.joint.flatMap { Scene3DJointInfo($0, of: figure) } }
            let pinned = joint?.limb.map(session.editor.pins.contains) ?? false
            return Scene3DSelection(layerID: session.layerID, figureName: "Figure \(number)",
                                    lookingAround: scene.map { $0.camera != session.editor.freeView } ?? false,
                                    joint: joint, pinned: pinned,
                                    curls: joint?.hand.flatMap { side in figure?.curls(side) },
                                    step: layers.first { $0.id == session.layerID }?.layerScene3D
                                        .flatMap { $0.tracks.isEmpty ? nil : $0.step },
                                    lens: session.editor.freeView.projection == .perspective
                                        ? session.editor.freeView.lens : nil)
        }
        if next != scene3DSelection { scene3DSelection = next }
    }

    /// Asks the session's lane for work on the engine, given the scene's numbers, the free view, the frame and the
    /// canvas as they stand when the lane is free (latest wins: a newer ask replaces one not yet started).
    private func requestScene3DWork(_ session: Scene3DSession,
                                    _ work: @escaping (Scene3DLiveEngine, Scene3DLayer, Engine3D.Camera, Int,
                                                       Engine3D.CanvasSize) -> LatestWins.Landing) {
        MainActor.assumeIsolated {
            session.lane.request { [weak self] in
                guard let self, self.scene3DSession === session,
                      let scene = self.scene3DAtPlayhead(layerID: session.layerID),
                      let canvas = self.scene3DCanvas else { return nil }
                let engine = session.engine, camera = session.editor.freeView, frame = self.currentFrame
                return { work(engine, scene, camera, frame, canvas) }
            }
        }
    }

    /// **The live picture** (§4.5): the free view at display resolution over the window on screen, rendered on
    /// the lane, cancellable at every tile; its landing swaps it onto the 3D layer's host.
    func requestScene3DPicture() {
        guard let session = scene3DSession, let viewport = scene3DLiveViewport else { return }
        let budget = scene3DBudget
        // Read at the mint, as the scene is: the pose a gesture holds, the figure and the pins.
        requestScene3DWork(session) { [held = session.held, figure = session.editor.figure,
                                       pins = session.editor.pins] engine, document, camera, frame, canvas in
            let (scene, solved) = engine.holding(held, figure: figure, in: document, camera: camera, canvas: canvas,
                                                 pins: pins)
            let window = Engine3D.CanvasWindow(x: Float(viewport.window.minX), y: Float(viewport.window.minY),
                                               width: Float(viewport.window.width),
                                               height: Float(viewport.window.height))
            let rendered = try? engine.render(scene, camera: camera, frame: frame, canvas: canvas, window: window,
                                              pixelsPerPoint: Float(viewport.pixelsPerPoint), budget: budget,
                                              checkpoint: { try JobContext.current?.checkpoint() })
            let image = rendered.flatMap { Scene3DPictures.image(width: $0.width, height: $0.height,
                                                                 bytes: Data($0.bytes)) }
            let frameShown = camera == scene.camera ? nil
                : Scene3DFreeView.shotFrame(scene.camera, in: camera, canvas: canvas)
            let gizmo = camera == scene.camera ? []
                : Scene3DFreeView.cameraGizmo(scene.camera, in: camera, canvas: canvas)
            let dots = engine.dots(of: figure, in: scene, camera: camera, canvas: canvas)
            var answer: (drag: UUID, moves: Int, figure: Scene3DFigure)?
            if case .drag(let drag)? = held, let solved { answer = (drag.id, drag.moves, solved) }
            return { [weak self] in
                guard let self, self.scene3DSession === session, let image else { return }
                if let answer { session.solved = answer }
                session.dots = dots
                self.setScene3DShown(Scene3DLivePicture(layerID: session.layerID, image: image,
                                                        window: viewport.window, shotFrame: frameShown,
                                                        cameraGizmo: gizmo, dots: dots))
                self.landScene3DDragIfLifted(session)
            }
        }
    }

    /// Swaps the live picture; the first one up and the last one down change which hosts draw themselves
    /// (`heldHostLayerIndices`), so those two publish.
    private func setScene3DShown(_ shown: Scene3DLivePicture?) {
        let flips = (scene3DShown == nil) != (shown == nil)
        let outgoing = scene3DShown
        scene3DShown = shown
        if flips { objectWillChange.send() }
        onScene3DPictureMoved?()
        // The picture it replaces is display-sized (14 MiB at 1080 × 810 pt on a 2× screen) and freeing it is
        // canvas-sized work: its last reference goes down off main (SCHEDULER rule 1).
        if let outgoing { DispatchQueue.global(qos: .utility).async { withExtendedLifetime(outgoing) {} } }
    }
}
