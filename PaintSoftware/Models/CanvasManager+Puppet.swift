import CoreGraphics
import Foundation
import UIKit

// MARK: - Puppet on a vector float (TODO 12, PUPPET_WARP.md P2) and on a raster piece (P3)
//
// A raster piece (the raster Move's `FloatingPiece`) bends the same way: the same pins, rig and lane; the
// job also writes the lattice as a map and resamples the lifted picture once (`PuppetRasterBend`) — at
// display resolution while the pins move (the floating overlay shows it in the piece's place), at canvas
// resolution for the commit, which becomes the piece's picture and is set down with the raster Move's one step.
//
// The pins live on the main thread as ids and targets, so a pin is drawn the moment it is tapped; the rig
// (`PuppetRig`, the lattice and its factorisation) lives on one latest-wins lane and is touched by nothing
// else. Each request's mint hands the lane every pin edit made since the last job, in order, and the
// targets as they are now; the job applies them, solves, and maps every carried element through the bend
// (`LatticeWarp` → `VectorWarp.mapping`, points only). Its landing puts the bent lists in the held windows
// the canvas draws (`HeldEdit.celContent`) — nothing is written until the commit, which is one nudge-shaped
// undo step through the float's `PointWarp` arm and then puts the piece down (owner, Dec 4, Q1).
//
// The session opens on the first touch on the piece in the Puppet mode (`puppetGestureBegan`), not when the
// mode is picked, so picking it costs nothing. Each touch on the piece is one pin action (owner, Dec 4, Q3):
// Undo before the commit steps back the last drop, drag or removal; Redo takes it again. The session never
// outlives its float (`CanvasManager.vectorFloat`'s `didSet`).

/// One pin as the main thread knows it: what the overlay draws.
struct PuppetPin: Equatable {
    let id: PuppetRig.PinID
    let droppedAt: CGPoint
    /// Where the pin is now, in the piece's shown space.
    var point: CGPoint

    init(id: PuppetRig.PinID, point: CGPoint) {
        self.id = id
        self.droppedAt = point
        self.point = point
    }
}

/// **The lane's half of a Puppet session** — the rig and the lists it bends. Created on the main thread
/// with no rig; the first job builds the mesh, so entering Puppet costs main nothing canvas-sized.
/// Touched only by the session's `LatestWins` jobs, one at a time.
nonisolated final class PuppetWarpWork: @unchecked Sendable {
    /// One carried cel: its whole list as the bend began, the ids that bend, and the pose each is shown by.
    struct Part {
        let celID: UUID
        let elements: [VectorElement]
        let insideIDs: Set<UUID>
        let poses: [UUID: PoseMap]
        /// The cel's `VectorCanvas.contentVersion` when `elements` was read: the commit writes the lane's lists only
        /// onto the list they were mapped from.
        let sourceVersion: Int
    }

    enum PinEdit: Equatable {
        case drop(PuppetRig.PinID, at: CGPoint)
        case remove(PuppetRig.PinID)
        /// A removed pin put back on the lattice point it held — a removal stepped back, or a drop taken again.
        case restore(PuppetRig.PinID)
    }

    /// What one job answers.
    struct Step {
        let warp: LatticeWarp?
        /// Each cel's bent list, by cel id.
        let lists: [UUID: [VectorElement]]
        /// Pins the rig refused (no ink under them): the main thread takes them back off the overlay.
        let refused: [PuppetRig.PinID]
        /// **The commit, made on the lane** — the settling job's answer only (SCHEDULER.md rule 2: the commit re-mapped
        /// every point on main, 14–16 ms at 18,300 points, BUGS.md Dec 6). Main writes it and maps nothing.
        var commit: Commit?
        var correction: DrawingCorrection?
        /// Whether the mesh has converged; if not, the lane is asked again with nothing changed.
        let settled: Bool
        /// The selection's outline as the bend carries it — the marching ants (§5); nil with no selection.
        let outline: CGPath?
        /// A raster piece's bent picture (§3.5), when the job was asked for one.
        var picture: PuppetRasterBend.Picture? = nil
        /// The texels per shown point `picture` was made at.
        var pictureScale: CGFloat? = nil
    }

    /// A lifted raster picture to bend (the raster Move's `FloatingPiece`): the picture and the four corners
    /// it is shown on. Read into pixels on the lane, with the rig.
    struct RasterInput {
        let image: CGImage
        let shownQuad: Quad
    }

    /// **What a vector commit writes**: each cel's bent list as written (`written(_:of:marksPrecision:)`), for the cels
    /// the bend changed, and the float's lift rebased on the bend (`VectorFloat.lift(bentBy:now:)`).
    struct Commit {
        let lists: [UUID: [VectorElement]]
        var lift: VectorFloat.Lift?
    }

    private(set) var parts: [Part]
    let drawing: InbetweenWarp?
    private var frame: DrawingCorrection.Frame?
    let rasterInput: RasterInput?
    /// The raster half, made from `rasterInput` with the rig.
    private(set) var raster: PuppetRasterBend?
    /// The selection's outline as the session began, in shown space; nil when nothing is selected.
    let selectionOutline: CGPath?
    private(set) var rig: PuppetRig?
    /// The outline embedded in the rest mesh, made with the rig.
    private var outlineCarrier: LatticeOutline?

    init(parts: [Part], raster: RasterInput? = nil, selectionOutline: CGPath? = nil,
         drawing: InbetweenWarp? = nil) {
        self.drawing = drawing
        self.parts = parts
        self.rasterInput = raster
        self.selectionOutline = selectionOutline
    }

    /// The bytes one session holds on the lane — the lattice, its edge terms and the sparse factor, all
    /// bounded by `PuppetRig.cellsAcrossLongSide` (≤ 35² vertices). INFERRED; a generous ceiling.
    static let peakBytes = 4 << 20

    /// Apply `edits` in order, move the pins to `targets`, solve — one short call, or to convergence when
    /// `settling` (the commit) — and bend every part. `pictureScale` asks for a raster piece's bent picture at
    /// that many texels per shown point (display resolution live, 1 at the commit); nil asks for none.
    func step(edits: [PinEdit], targets: [PuppetRig.PinID: CGPoint], rigidity: CGFloat = 1,
              settling: Bool = false, pictureScale: CGFloat? = nil, marksPrecision: Bool = false) -> Step {
        if let drawing, frame == nil, let raw = drawing.frame() {
            frame = raw
            let elements = drawing.drawing(raw)
            let ids = Set(elements.map(\.id))
            let poses = drawing.placement.ink.map { pose in Dictionary(uniqueKeysWithValues: ids.map { ($0, pose) }) } ?? [:]
            parts = [Part(celID: drawing.identity.celID, elements: elements, insideIDs: ids,
                          poses: poses, sourceVersion: drawing.identity.vectorDocumentVersion)]
        }
        if raster == nil, let input = rasterInput { raster = PuppetRasterBend(image: input.image, shownQuad: input.shownQuad) }
        if self.rig == nil, let rig = makeRig() {
            self.rig = rig
            outlineCarrier = selectionOutline.map { LatticeOutline($0, rest: rig.rest) }
        }
        let rig = self.rig
        rig?.rigidity = rigidity
        guard let rig else {
            let dropped = edits.compactMap { edit -> PuppetRig.PinID? in
                if case .drop(let id, _) = edit { return id }
                return nil
            }
            return Step(warp: nil, lists: [:], refused: dropped, settled: true, outline: nil)
        }
        var refused: [PuppetRig.PinID] = []
        for edit in edits {
            switch edit {
            case .drop(let id, let point): if !rig.dropPin(at: point, id: id) { refused.append(id) }
            case .remove(let id): rig.removePin(id)
            case .restore(let id): rig.restorePin(id)
            }
        }
        var bent = rig.solve(targets: targets)
        if settling { bent = rig.settle() }
        let warp = LatticeWarp(rest: rig.rest, bent: bent)
        var lists: [UUID: [VectorElement]] = [:]
        var correction: DrawingCorrection?
        if let drawing, let frame, let part = parts.first {
            // A tool switch may need to write the last displayed answer immediately. Compute its
            // correction on this lane from the very points used to show it.
            lists[part.celID] = part.elements
            correction = frame.correcting(drawing.recipe.correction, through: warp, pose: drawing.placement.ink) {
                lists[part.celID] = $0.displayList
            }
        } else {
            for part in parts {
                lists[part.celID] = VectorWarp.mapping(part.elements, through: warp, selectedIDs: part.insideIDs,
                                                       poses: part.poses)
            }
        }
        let picture = pictureScale.flatMap { scale in raster?.picture(rest: rig.rest, bent: bent, scale: scale) }
        var step = Step(warp: warp, lists: lists, refused: refused, settled: rig.isSettled,
                        outline: outlineCarrier?.carried(by: bent), picture: picture,
                        pictureScale: picture == nil ? nil : pictureScale)
        if drawing != nil { step.correction = correction }
        else if settling { step.commit = Commit(lists: Self.written(lists, of: parts, marksPrecision: marksPrecision)) }
        return step
    }

    /// **Bent lists as a commit writes them** — Keep Full Precision marks on the strokes the bend moved, and only the
    /// cels it changed. The settling job answers this (`Step.commit`); a door that lands a live answer without it
    /// (`CanvasManager.landPuppetNow`) calls it on main, which is linear in the carried elements and never a re-map.
    static func written(_ lists: [UUID: [VectorElement]], of parts: [Part],
                        marksPrecision: Bool) -> [UUID: [VectorElement]] {
        var written: [UUID: [VectorElement]] = [:]
        for part in parts {
            guard var list = lists[part.celID] else { continue }
            if marksPrecision {
                list = zip(part.elements, list).map { old, new in
                    guard case .stroke(let stroke) = new, new != old else { return new }
                    return .stroke(stroke.markedPrecise())
                }
            }
            if list != part.elements { written[part.celID] = list }
        }
        return written
    }

    /// The mesh over the carried ink as it is shown: each stroke sample and fill box, padded by the
    /// stroke's half width, marks the cells it touches.
    private func makeRig() -> PuppetRig? {
        var ink: [CGRect] = raster?.inkRects() ?? []
        for part in parts {
            for element in part.elements where part.insideIDs.contains(element.id) {
                let pose = part.poses[element.id]
                func shown(_ p: CGPoint) -> CGPoint { pose?.applied(to: p) ?? p }
                switch element {
                case .stroke(let stroke):
                    let pad = max(stroke.size / 2, 0.5)
                    for p in stroke.samples.positions {
                        let q = shown(p)
                        ink.append(CGRect(x: q.x - pad, y: q.y - pad, width: pad * 2, height: pad * 2))
                    }
                case .fill(let fill):
                    guard let box = fill.cgPath?.boundingBoxOfPath, !box.isNull else { continue }
                    let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                                   CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)].map(shown)
                    ink.append(corners.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) })
                case .image, .video, .stream, .text:
                    continue
                }
            }
        }
        let bounds = ink.reduce(CGRect.null) { $0.union($1) }
        guard !bounds.isNull, bounds.width.isFinite, bounds.height.isFinite else { return nil }
        return PuppetRig(lattice: PuppetRig.lattice(covering: bounds, ink: ink))
    }
}

/// **One pin action** (owner, Dec 4, Q3): the pins as one touch on the piece found them and as it left them —
/// a drop, a drag (Q2's drop-and-drag included) or a removal. Undo goes from `after` back to `before`.
struct PuppetPinAction: Equatable {
    let before: [PuppetPin]
    let after: [PuppetPin]

    /// A drag from bare ink drops a pin and bends on the same touch (Q2). A tap alone
    /// leaves that new pin exactly where it was dropped.
    var drags: Bool {
        after.contains { pin in
            let start = before.first { $0.id == pin.id }?.point ?? pin.droppedAt
            return start != pin.point
        }
    }
}

/// **A Puppet session on the main thread** — `CanvasManager.puppet`.
struct PuppetSession {
    let work: PuppetWarpWork
    /// The live element edit the bent lists are held in, one per shown part.
    var edits: [ElementEditSession]
    var pins: [PuppetPin] = []
    /// Pin edits not yet handed to the lane, in order.
    var pendingEdits: [PuppetWarpWork.PinEdit] = []
    /// The newest bend the lane answered — what a commit writes.
    var latest: PuppetWarpWork.Step?
    /// The pin actions taken, oldest first, and the ones stepped back, newest last (Q3).
    var actions: [PuppetPinAction] = []
    var undone: [PuppetPinAction] = []
    /// The pins as the touch in progress found them — nil between touches.
    var touchStart: [PuppetPin]?
    /// Whether the held windows have been given a bent list yet: until then they show the cel as it is.
    var holdsBend = false
    /// Whether the artist changed something since the lane last minted a job — a pin, a target, the
    /// stiffness. A job with nothing new is the mesh settling.
    var freshInput = false
    /// When the windows were last given a bend (`ProcessInfo.systemUptime`): a settling mesh re-asks the
    /// lane every few milliseconds, and each new window picture cancels the one still being drawn
    /// (latest wins), so settling answers are shown at most every `settlingPictureInterval`.
    var lastHeld: TimeInterval = 0
    static let settlingPictureInterval: TimeInterval = 0.25
    /// The commit is waiting for the lane's answer to the last edit.
    var committing = false
    /// The commit writes the bend into the piece and leaves it up — a raster piece leaving Puppet for another
    /// mode (§8 Q6), whose canvas-resolution picture the lane makes first.
    var keepsFloating = false
    /// Whether the session bends a raster piece (`FloatingPiece`) rather than a vector float.
    var bendsRaster: Bool { work.rasterInput != nil }
    private var nextPinID: PuppetRig.PinID = 0

    /// Whether any drag stands in the actions taken: a session with none commits nothing (Puppet with no
    /// drag is a no-op and records nothing, PUPPET_WARP.md §7.2), and one whose drags were all stepped
    /// back is that session again.
    var bent: Bool { actions.contains(where: \.drags) }

    /// Whether the windows should show the lane's answers: a drag taken, or **the touch in progress
    /// dragging** — the mesh can settle before the finger lifts, and a settled mesh asks nothing more, so
    /// an answer not shown during the drag would never be shown at all.
    var showsBend: Bool {
        bent || holdsBend || touchStart.map { PuppetPinAction(before: $0, after: pins).drags } == true
    }

    init(work: PuppetWarpWork, edits: [ElementEditSession]) {
        self.work = work
        self.edits = edits
    }

    mutating func mintPinID() -> PuppetRig.PinID {
        defer { nextPinID += 1 }
        return nextPinID
    }

    /// Pins the lane refused (no ink under them) leave the overlay and every pin action; an action left
    /// changing nothing goes too, so Undo never spends a press on a pin the artist never saw stay.
    mutating func forget(_ refused: [PuppetRig.PinID]) {
        let gone = Set(refused)
        pins.removeAll { gone.contains($0.id) }
        touchStart?.removeAll { gone.contains($0.id) }
        func strip(_ list: [PuppetPinAction]) -> [PuppetPinAction] {
            list.map { PuppetPinAction(before: $0.before.filter { !gone.contains($0.id) },
                                       after: $0.after.filter { !gone.contains($0.id) }) }
                .filter { $0.before != $0.after }
        }
        actions = strip(actions)
        undone = strip(undone)
    }
}

extension CanvasManager {
    /// Why Puppet cannot bend the float as it stands, in the artist's words, or nil when it can.
    /// The Move bar shows it, with Distort's, as `moveModeUnavailableReason`.
    var puppetUnavailableReason: String? {
        guard let float = vectorFloat else {
            switch floatingPiece?.kind {
            case nil, .move?, .duplicate?: return nil
            case .containerPose?, .effectBox?:
                return "Puppet bends drawn ink — this box poses what is below it and has no ink to bend."
            }
        }
        // Owner, Dec 4 (Q5): text, a placed picture or a video makes the piece unavailable, with a note.
        let carriesObject = float.parts.contains { part in
            part.liftedInside.values.contains {
                switch $0 { case .stroke, .fill: return false; case .image, .video, .stream, .text: return true }
            }
        }
        if carriesObject { return "Puppet bends drawn lines and fills — leave text, pictures and videos out of the selection." }
        if !float.rasterParts.isEmpty { return "Puppet bends one layer's ink — move the raster layer on its own to bend it." }
        if float.folder?.scope == .allFrames { return "Puppet bends the frame you see — switch the folder Move to This Frame." }
        return nil
    }

    var drawingPuppetIsUp: Bool { puppet?.work.drawing != nil }

    /// No Move box: the source drawing is derived. The same pin session opens directly on it.
    @discardableResult
    func beginDrawingPuppet() -> Bool {
        guard isInterpolateMode, commitAllInteractiveState(), heldLiquify == nil, let at = interpolationTarget else { return false }
        let layer = layers[at.layer], cel = layer.cels[at.cel]
        guard let input = inbetweenWarp(layerID: layer.id, cel: cel,
            placement: celContentPlacement(forLayerID: layer.id)) else {
            raise(.drawingSourceUnavailable)
            return false
        }
        pathSelected = false
        let work = PuppetWarpWork(parts: [], drawing: input)
        puppet = PuppetSession(work: work, edits: [])
        return true
    }

    /// Enters Puppet on the vector float: opens the held windows the bend is drawn in. Main does no mesh
    /// work; the lane builds the mesh on the first pin. False, and nothing opened, when Puppet is refused.
    @discardableResult
    func beginPuppet() -> Bool {
        guard puppet == nil, puppetUnavailableReason == nil else { return false }
        if vectorFloat == nil, let piece = floatingPiece { return beginRasterPuppet(piece) }
        guard let float = vectorFloat else { return false }
        var parts: [PuppetWarpWork.Part] = []
        var specs: [(spec: ElementEditSpec, window: CGRect)] = []
        for part in float.parts where part.isShown {
            guard let vector = vectorCanvas(of: part) else { return false }
            let elements = vector.elements
            parts.append(PuppetWarpWork.Part(celID: part.celID, elements: elements, insideIDs: part.insideIDs,
                                             poses: part.poses, sourceVersion: vector.contentVersion))
            // The window a bend may reach: the piece's box grown by its own size every way, on the cel.
            let piece = vector.editWindow(replacingWith: elements.filter { !part.insideIDs.contains($0.id) },
                                          rewriting: [])
            let reach = max(piece.width, piece.height)
            let window = piece.insetBy(dx: -reach, dy: -reach)
                .intersection(CGRect(origin: .zero, size: vector.size))
            specs.append((ElementEditSpec(layerID: part.layerID, celID: part.celID, vectorCanvas: vector,
                                          elementsBefore: elements, rewriting: part.insideIDs, extreme: elements),
                          window))
        }
        guard !parts.isEmpty else { return false }
        let edits = openPuppetWindows(specs)
        puppet = PuppetSession(work: PuppetWarpWork(parts: parts, selectionOutline: selection?.path), edits: edits)
        return true
    }

    /// A raster piece Puppet can bend floats (the raster Move's lifted picture).
    var puppetBendsRasterPiece: Bool {
        vectorFloat == nil && floatingPiece?.kind.carriesPixels == true
    }

    /// Whether the Puppet pins own the touches on the piece now: Puppet is the Move's mode, a piece floats,
    /// nothing refuses it and no commit is waiting on the lane.
    var puppetIsLive: Bool {
        (drawingPuppetIsUp || (transformMode == .puppet && (vectorFloat != nil || puppetBendsRasterPiece) && puppetUnavailableReason == nil))
            && puppet?.committing != true
    }

    /// Enters Puppet on a raster piece: nothing is read on main — the lane reads the picture into pixels and
    /// builds the mesh over its ink on the first pin. The ants are carried as the artist sees them.
    private func beginRasterPuppet(_ piece: FloatingPiece) -> Bool {
        guard piece.kind.carriesPixels, let image = piece.pieceImage.cgImage else { return false }
        let input = PuppetWarpWork.RasterInput(image: image, shownQuad: piece.canvasQuad)
        let outline = selection.map { Self.path($0.path, mappedBy: piece.antsMap.point) }
        puppet = PuppetSession(work: PuppetWarpWork(parts: [], raster: input, selectionOutline: outline), edits: [])
        return true
    }

    /// `path` with every point carried by `map` — a lasso's straight edges, a curve's control points.
    static func path(_ path: CGPath, mappedBy map: (CGPoint) -> CGPoint) -> CGPath {
        let out = CGMutablePath()
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint: out.move(to: map(e.points[0]))
            case .addLineToPoint: out.addLine(to: map(e.points[0]))
            case .addQuadCurveToPoint: out.addQuadCurve(to: map(e.points[1]), control: map(e.points[0]))
            case .addCurveToPoint: out.addCurve(to: map(e.points[2]), control1: map(e.points[0]), control2: map(e.points[1]))
            case .closeSubpath: out.closeSubpath()
            @unknown default: break
            }
        }
        return out
    }

    /// **A touch landed on the piece in Puppet** — opens the session on the first one (`beginPuppet`) and
    /// notes the pins as the touch found them, so the touch is one pin action when it lifts (Q3).
    @discardableResult
    func puppetGestureBegan() -> Bool {
        guard puppetIsLive else { return false }
        if puppet == nil, !beginPuppet() { return false }
        puppet?.touchStart = puppet?.pins
        return true
    }

    /// The touch on the piece lifted: what it did to the pins is one action, and a new action ends Redo.
    func puppetGestureEnded() {
        guard var session = puppet, let before = session.touchStart else { return }
        session.touchStart = nil
        if before != session.pins {
            session.actions.append(PuppetPinAction(before: before, after: session.pins))
            session.undone = []
        }
        puppet = session
    }

    /// **Undo before the commit** (owner, Dec 4, Q3): steps back the newest pin action. With none left the
    /// session closes, holding nothing, and the press goes on to the history — false says so.
    func undoPuppetPinAction() -> Bool {
        guard var session = puppet else { return false }
        if session.committing, drawingPuppetIsUp { return true }
        guard let action = session.actions.popLast() else {
            cancelPuppet()
            return false
        }
        session.undone.append(action)
        puppet = session
        movePuppetPins(to: action.before)
        return true
    }

    /// Takes a stepped-back pin action again. While a session is open Redo never reaches the history: a
    /// step there would change the float out from under the pins.
    func redoPuppetPinAction() {
        guard var session = puppet, !(session.committing && drawingPuppetIsUp),
              let action = session.undone.popLast() else { return }
        session.actions.append(action)
        puppet = session
        movePuppetPins(to: action.after)
    }

    /// The pins become `target`: the ones gone are removed, the ones back are restored on their lattice
    /// points, and every target moves — one lane request.
    private func movePuppetPins(to target: [PuppetPin]) {
        guard var session = puppet else { return }
        let now = Set(session.pins.map(\.id)), then = Set(target.map(\.id))
        for pin in session.pins where !then.contains(pin.id) { session.pendingEdits.append(.remove(pin.id)) }
        for pin in target where !now.contains(pin.id) { session.pendingEdits.append(.restore(pin.id)) }
        session.pins = target
        puppet = session
        requestPuppetStep()
    }

    /// The Stiffness slider (owner, Dec 4, Q4) moved: an open session re-solves at the new stiffness.
    func setPuppetStiffness(_ value: CGFloat) {
        let clamped = min(max(value, 0), 1)
        guard clamped != puppetStiffness else { return }
        puppetStiffness = clamped
        if puppet != nil { requestPuppetStep() }
    }

    /// Drops a pin at `point` (shown space) and returns its id; the overlay can draw it at once. The lane
    /// takes it back if there is no ink under it.
    @discardableResult
    func dropPuppetPin(at point: CGPoint) -> PuppetRig.PinID? {
        guard var session = puppet, !session.committing else { return nil }
        let id = session.mintPinID()
        session.pins.append(PuppetPin(id: id, point: point))
        session.pendingEdits.append(.drop(id, at: point))
        puppet = session
        requestPuppetStep()
        return id
    }

    func removePuppetPin(_ id: PuppetRig.PinID) {
        guard var session = puppet, !session.committing,
              let index = session.pins.firstIndex(where: { $0.id == id }) else { return }
        session.pins.remove(at: index)
        session.pendingEdits.append(.remove(id))
        puppet = session
        requestPuppetStep()
    }

    /// One frame of a pin drag: the target moves on main; the lane solves the newest target only.
    func dragPuppetPin(_ id: PuppetRig.PinID, to point: CGPoint) {
        guard var session = puppet, !session.committing,
              let index = session.pins.firstIndex(where: { $0.id == id }) else { return }
        guard session.pins[index].point != point else { return }
        session.pins[index].point = point
        puppet = session
        requestPuppetStep()
    }

    /// **The commit button** — Done, a tap away and Move again, all three while a session is open: applies
    /// the bend as one "Puppet Warp" step and puts the piece down (Q1). With no drag standing it records
    /// nothing and only puts the piece down. The write waits for the lane's settled answer to the last
    /// edit; main does not.
    func commitPuppet() {
        guard var session = puppet, !session.committing else { return }
        session.touchStart = nil
        session.committing = true
        puppet = session
        requestPuppetStep()
    }

    /// **Lands a vector bend now, without the lane** — the doors that cannot wait for it: a save, a tool or
    /// layer switch (`commitVectorFloatIfNeeded`), and leaving the Puppet mode for another one, which keeps the
    /// piece floating (`leavePuppetMode`). Writes the newest bend the lane answered, which is the one the artist
    /// is looking at: a vector bend is points, the same at any resolution. A raster bend never lands this way —
    /// its picture on screen is the screen's resolution (`setDownRasterPuppet`).
    func landPuppetNow() {
        guard let session = puppet, !session.bendsRaster else { return }
        MainActor.assumeIsolated { puppetPictures.cancel() }
        landPuppet(session)
    }

    /// Whether a raster piece's bend stands on the pins, not yet set down — what a door that puts the piece down
    /// waits for (§3.5).
    var rasterPuppetHoldsBend: Bool { puppet.map { $0.bendsRaster && $0.bent } == true }

    /// **A door puts a bent raster piece down** — a save, a tool, layer or frame switch, any edit that needs the
    /// canvas: the lane makes the bend's picture at canvas resolution and the piece goes down with it as the raster
    /// Move's one step (`finishPuppetCommit`). Main waits for nothing; the piece stays up, bent, meanwhile. A
    /// mode switch's commit already on the lane (`keepsFloating`) is turned into the set-down.
    func setDownRasterPuppet() {
        guard var session = puppet, session.bendsRaster else { return }
        let asks = !session.committing
        session.touchStart = nil
        session.committing = true
        session.keepsFloating = false
        puppet = session
        if asks { requestPuppetStep() }
    }

    /// **Runs `body` once a bent raster piece is down** — or its session ended without it — on main, after the
    /// landing has returned, and starts the set-down; false and nothing run when no raster bend stands.
    @discardableResult
    func whenRasterPuppetLands(_ body: @escaping () -> Void) -> Bool {
        guard rasterPuppetHoldsBend else { return false }
        puppetEndWaiters.append(body)
        setDownRasterPuppet()
        return true
    }

    /// **Runs `body` once no edit holds the canvas off main** — a Liquify stroke's lift, a raster Puppet piece's
    /// set-down, a raster Move's set-down (each started here), the settled bend Done asked for on a live in-between —
    /// what a save waits on; false and nothing run when none is held. A Puppet set-down ends in the Move's, so each
    /// ending asks again.
    @discardableResult
    func whenHeldEditsLand(_ body: @escaping () -> Void) -> Bool {
        let again = { [weak self] in if self?.whenHeldEditsLand(body) != true { body() } }
        if drawingPuppetIsUp, puppet?.committing == true {
            puppetEndWaiters.append(again)
            return true
        }
        return whenLiquifyEnds(again) || whenRasterPuppetLands(again) || whenMoveSetDownLands(again)
    }

    func runPuppetEndWaiters() {
        guard !puppetEndWaiters.isEmpty else { return }
        let waiters = puppetEndWaiters
        puppetEndWaiters = []
        DispatchQueue.main.async { waiters.forEach { $0() } }
    }

    /// Leaves Puppet with nothing written — the windows go and the float is as it was.
    func cancelPuppet() {
        guard let session = puppet else { return }
        MainActor.assumeIsolated { puppetPictures.cancel() }
        puppet = nil
        puppetAnts = nil
        puppetPicture = nil
        if !session.bendsRaster { endLiveCelContentEdit() }
    }

    private func openPuppetWindows(_ specs: [(spec: ElementEditSpec, window: CGRect)]) -> [ElementEditSession] {
        var windows: [LiveCelContentEdit] = []
        let sessions = specs.map { item -> ElementEditSession in
            let spec = item.spec
            let session = ElementEditSession(layerID: spec.layerID, celID: spec.celID,
                                             vectorCanvas: spec.vectorCanvas,
                                             elementsBefore: spec.elementsBefore, rewriting: spec.rewriting)
            guard !item.window.isEmpty, shownThroughOnePose(celID: spec.celID, in: spec.layerID,
                                                            elements: spec.elementsBefore) else { return session }
            let backing = layers.first { $0.id == spec.layerID }?.cels.first { $0.id == spec.celID }
                .flatMap(CelPixelSnapshot.init)
            windows.append(LiveCelContentEdit(layerID: spec.layerID, celID: spec.celID,
                                              vectorCanvas: spec.vectorCanvas, pixelSnapshot: backing,
                                              window: item.window, rewriting: spec.rewriting,
                                              elements: spec.elementsBefore))
            return session
        }
        if !windows.isEmpty { beginLiveEdit(.celContent(windows)) }
        return sessions
    }

    /// Asks the lane for the bend as the pins stand. `fresh` is false only for the settling re-ask.
    private func requestPuppetStep(fresh: Bool = true) {
        if fresh { puppet?.freshInput = true }
        MainActor.assumeIsolated {
            puppetPictures.request { [weak self] in
                guard let self, var session = self.puppet else { return nil }
                let work = session.work
                let fresh = session.freshInput
                session.freshInput = false
                let edits = session.pendingEdits
                let targets = Dictionary(uniqueKeysWithValues: session.pins.map { ($0.id, $0.point) })
                let commits = session.committing
                let rigidity = self.puppetStiffness
                let marksPrecision = self.preserveMovePrecision
                // The vector commit's rebased lift is made with the bend, on the lane.
                let float = commits && !session.bendsRaster ? self.vectorFloat : nil
                let now = float.map(Self.liftToNow(of:))
                // A raster piece's picture: canvas resolution for the commit, the screen's while the pins move.
                let pictureScale: CGFloat? = session.bendsRaster
                    ? (commits ? 1 : min(1, max(self.puppetPicturePixelsPerPoint, 0.05))) : nil
                session.pendingEdits = []
                self.puppet = session
                return {
                    if Self.puppetStepDelay > 0 { Thread.sleep(forTimeInterval: Self.puppetStepDelay) }
                    // Admitted whole for the job's life, as every R1 job is (SCHEDULER.md rule 5).
                    let grant = MemoryBudget.shared.admit(PuppetWarpWork.peakBytes, as: .answer)
                    var step = grant.map { _ in work.step(edits: edits, targets: targets, rigidity: rigidity,
                                                          settling: commits, pictureScale: pictureScale,
                                                          marksPrecision: marksPrecision) }
                    if let float, let now, let warp = step?.warp, step?.commit != nil {
                        step?.commit?.lift = float.lift(bentBy: warp, now: now)
                    }
                    withExtendedLifetime(grant) {}
                    return { [weak self] in
                        guard let self, var session = self.puppet, session.work === work else { return }
                        guard let step else {
                            self.raise(.drawingSourceUnavailable)
                            self.cancelPuppet()
                            return
                        }
                        if !step.refused.isEmpty { session.forget(step.refused) }
                        session.latest = step
                        if commits, session.bendsRaster, session.bent, step.picture == nil {
                            // The canvas-resolution picture was refused (memory): said out loud, and the bend
                            // stays on the pins — nothing is set down without it. What waited goes on.
                            self.raise(.drawingSourceUnavailable)
                            session.committing = false
                            session.keepsFloating = false
                            self.puppet = session
                            return self.runPuppetEndWaiters()
                        }
                        if commits { return self.finishPuppetCommit(session) }
                        // The windows show the cel as it is until the first bend, and after it every answer
                        // to the artist, the settled one, and a settling one no oftener than the interval.
                        let now = ProcessInfo.processInfo.systemUptime
                        let holds = session.showsBend
                            && (fresh || step.settled
                                || now - session.lastHeld >= PuppetSession.settlingPictureInterval)
                        if holds {
                            session.holdsBend = true
                            session.lastHeld = now
                        }
                        self.puppet = session
                        // Not converged: ask again with nothing changed; a newer edit's request replaces it.
                        if !step.settled { self.requestPuppetStep(fresh: false) }
                        guard holds else { return }
                        if session.bendsRaster {
                            self.puppetPicture = step.picture.map { (image: $0.image, frame: $0.frame) }
                        } else {
                            if let drawing = work.drawing, let part = work.parts.first,
                               let list = step.lists[part.celID], let at = self.celIndices(forCel: part.celID, inLayer: drawing.layerID),
                               let vector = self.layers[at.layer].cels[at.cel].vector {
                                let window = LiveCelContentEdit(layerID: drawing.layerID, celID: part.celID,
                                    vectorCanvas: vector, window: CGRect(origin: .zero, size: vector.size),
                                    rewriting: part.insideIDs, elements: list,
                                    tick: (self.liveCelContentEdits.first?.tick ?? 0) + 1,
                                    previewScale: min(1, self.puppetPicturePixelsPerPoint))
                                if self.liveCelContentEdits.isEmpty { self.beginLiveEdit(.celContent([window])) }
                                self.holdLiveEdit(.celContent([window]))
                                return
                            }
                            self.holdElementEdits(step.lists, in: &session.edits)
                            self.puppet?.edits = session.edits
                        }
                        // The ants go with the picture they outline (§5).
                        self.puppetAnts = step.outline
                    }
                }
            }
        }
    }

    private func finishPuppetCommit(_ session: PuppetSession) {
        landPuppet(session)
        if session.keepsFloating { return }
        if session.bendsRaster { commitFloatingPieceIfNeeded() } else { commitVectorFloatIfNeeded() }
    }

    /// **Leaving Puppet for another mode** (§8 Q6): a vector bend is written now; a raster piece's bend waits
    /// for the lane's canvas-resolution picture (the live one is at the screen's), and the piece stays up
    /// showing the live picture meanwhile.
    func leavePuppetMode() {
        guard var session = puppet else { return }
        guard session.bendsRaster else { return landPuppetNow() }
        guard !session.committing else { return }
        session.touchStart = nil
        session.committing = true
        session.keepsFloating = true
        puppet = session
        requestPuppetStep()
    }

    /// The bend written as the one "Puppet Warp" step, when a drag stands — the selection with it, as the
    /// ants showed it — then the windows go and the session with them. The write lands first: the host
    /// keeps the bent picture over the cel until a render of the written list replaces it, and the ants
    /// keep the bent outline until the written selection replaces it.
    private func landPuppet(_ session: PuppetSession) {
        puppet = nil
        if let input = session.work.drawing {
            if session.bent, let correction = session.latest?.correction {
                landInbetweenWarp(correction, on: input, label: .puppetWarp)
            }
            endLiveCelContentEdit()
            return
        }
        if session.bendsRaster {
            if session.bent, let latest = session.latest, latest.pictureScale == 1, let picture = latest.picture { bendFloatingPiece(to: picture, outline: latest.outline) }
            puppetAnts = nil
            puppetPicture = nil
            return
        }
        if session.bent, let latest = session.latest, let warp = latest.warp {
            // The commit's answer carries the lists as written and the rebased lift, made on the lane. A door that
            // cannot wait for it (`landPuppetNow`: a save, a tool switch, a mode switch) writes the newest answer's
            // lists, already mapped, and rebases the lift here.
            let versions = Dictionary(uniqueKeysWithValues: session.work.parts.map { ($0.celID, $0.sourceVersion) })
            let commit = latest.commit ?? PuppetWarpWork.Commit(
                lists: PuppetWarpWork.written(latest.lists, of: session.work.parts, marksPrecision: preserveMovePrecision),
                lift: vectorFloat.flatMap { $0.lift(bentBy: warp, now: Self.liftToNow(of: $0)) })
            warpVectorFloat(commit, versions: versions, label: .puppetWarp,
                            outline: latest.outline)
        }
        puppetAnts = nil
        endLiveCelContentEdit()
    }

    /// **The bent picture becomes the raster piece** (§3.8): the piece is the picture, upright and unscaled
    /// over the bent bounds, and its lift is rebased there, so the ants are the bent outline with no map and
    /// the next mode's box hugs the bent piece. Nothing is written to a cel: the raster Move's set-down is
    /// the one undo step. The picture is the commit's, at canvas resolution (`pictureScale` 1).
    private func bendFloatingPiece(to picture: PuppetRasterBend.Picture, outline: CGPath?) {
        guard var piece = floatingPiece else { return }
        let image = picture.image
        let frame = picture.frame
        let placed = FloatingTransform(position: CGPoint(x: frame.midX, y: frame.midY), scaleX: 1, scaleY: 1, rotation: 0)
        piece.pieceImage = UIImage(cgImage: image, scale: CGFloat(picture.width) / max(frame.width, 1), orientation: .up)
        piece.baseSize = frame.size
        piece.transform = placed
        piece.liftTransform = placed
        piece.distortQuad = nil
        floatingPiece = piece
        if let outline, var shown = selection {
            shown.path = outline
            shown.bounds = outline.boundingBoxOfPath
            selection = shown
        }
    }
}
