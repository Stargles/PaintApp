import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - A live edit of one cel's display list, held off the document and settled as one undo step
//
// Two panels edit the objects already on a vector cel while the artist watches: the Select panel's
// Colour, Size and Opacity (`SelectionEditSession`, a drag) and the gradient panel
// (`GradientEditSession`, the panel's whole life). They are the same edit in four verbs, written once
// here, and each session adds only what is its own — what the edit rewrites and who decides it changed
// anything:
//
// - **begin** (`beginElementEdit`) takes the list as the artist found it, names the ids the edit may
//   rewrite, and lifts the cel's picture of them into a held window the canvas draws;
// - **hold** (`holdElementEdit`) puts a rewritten list in that window, every tick, and writes
//   **nothing** — not the cel, not the version, not a SwiftUI pass;
// - **commit** (`recordElementEdit`) writes the final list into the cel once and registers one undo
//   step from the list found to the list let go of;
// - **revert** (`revertElementEdit`) lets the window go. The document was never touched, so there is
//   nothing to put back — a cancel, and an edit that ended where it began.
//
// **Why the edit is held rather than written.** A tick used to be a document write
// (`VectorCanvas.restoreElements`), and a document write is a lot: a new version, so a SwiftUI pass,
// a new bake key and a re-bake, a re-minted live pair, a re-built onion skin, a thumbnail — and a new
// canvas-sized picture of the cel for Core Animation to copy to the render server, ten times a second
// for as long as a finger drags a slider. On the owner's 4096² document on an iPad 9 that killed the
// render server twice in a minute (TODO (173), PERFORMANCE.md §29). It is the adjustable fill's
// problem and its answer (`HeldEdit.fill`, TODO (157)): the picture lives off the document,
// the cel's host draws it, and the commit writes once. What differs is that a fill adds pixels and an
// edit *replaces* them, so the host punches the base out under the window (`StrokeCanvasView
// .showHeldEdit`) the way a vector eraser's stroke does.
//
// **The text session is not one of these, and what differs is real.** Its draft lives in a tier of its
// own (`textRecipe`, `textFrame`) while the object it reopened stays in the list, merely suppressed
// from the flatten, so there is no list to rewrite and no snapshot to take at the start; it can begin
// on a raster layer and bake to pixels, or add an object that was never in the list or remove one; and
// it ends by `VectorCanvas.commitTextEdit` rather than by a write. What it shares is the commit's last
// step, `registerVectorElementsUndo`, which already is the one door every whole-list undo goes through.

/// **What one live edit of a cel's display list holds from the first tick to its end** — the cel it
/// is on, the list as the artist found it, the ids it may rewrite, the window its picture covers and
/// the list its newest tick put there.
struct ElementEditSession {
    let layerID: UUID
    let celID: UUID
    let vectorCanvas: VectorCanvas
    /// The display list as the artist found it — what the commit's undo step puts back.
    let elementsBefore: [VectorElement]
    /// The ids a tick may rewrite — `ElementSwap.rewritesInPlace`'s operand, over-declared on purpose:
    /// an id here that did not change costs its own footprint of window, an id left out that did is
    /// a wrong picture.
    let rewriting: Set<UUID>
    /// **The list the newest tick put in the window**, or nil before any has — the list the commit
    /// writes. A tick is a pure function of the control's value (`working` rewritten), so this is
    /// never read to compute the next one.
    var held: [VectorElement]?

    /// Whether any tick has been held. False for a panel opened and closed untouched, which ends with
    /// no step.
    var applied: Bool { held != nil }
}

/// **What one cel's live edit begins from** — `beginElementEdits`' operand, the arguments of
/// `ElementEditSession` and `extreme`, the list at the control's furthest value that sizes the window.
struct ElementEditSpec {
    let layerID: UUID
    let celID: UUID
    let vectorCanvas: VectorCanvas
    let elementsBefore: [VectorElement]
    let rewriting: Set<UUID>
    let extreme: [VectorElement]
}

/// **The picture of a live element edit, as the canvas shows it** — `HeldEdit.celContent`:
/// the cel it is on, the rectangle it replaces and the list that rectangle is drawn from. The canvas's
/// own picture of the cel is the base underneath, with a hole punched where this window is.
struct LiveCelContentEdit {
    let layerID: UUID
    let celID: UUID
    let vectorCanvas: VectorCanvas?
    /// Immutable backing underneath the edited display list; replacement windows show the full cel.
    var pixelSnapshot: CelPixelSnapshot? = nil
    /// **Where the picture is, in canvas points** — the union of what the edit's ids drew before and
    /// everywhere any value of its control can make them draw (`VectorCanvas.editWindow`). Fixed for
    /// the life of the edit, so the window's surfaces are made once; the whole canvas when no smaller
    /// rectangle can be proved.
    let window: CGRect
    /// The ids the list holds under their own id with content the cel does not have — the edit's
    /// `rewriting`, so a footprint measured for the cel's own copy is never used to skip one.
    let rewriting: Set<UUID>
    /// The display list the window is drawn from — the edit's newest tick.
    var elements: [VectorElement]
    /// Moves on every tick, so a host can tell a picture it has shown from one it has not.
    var tick = 0
    /// A Liquify tick's finished picture (`LiquifyFrame`): the window is the live region and the picture is ready —
    /// the host draws it and never computes it.
    var liquify: LiquifyFrame? = nil
    var previewScale: CGFloat = 1

    /// A complete cel value shared by the host and composite; each renderer keeps native ink
    /// separate from sampled backing until the final window draw.
    func contentPicture() -> CelContentPicture? {
        let shown = picture()
        let references = Set(shown.elements.compactMap { $0.stream }.filter(\.rendersInPlace).map(\.id))
        // The ids the edit rewrites are drawn even where the cel hides them: a Puppet bend rewrites a
        // lifted piece, which the cel suppresses while it floats, and the window is the only place the
        // bend shows (the float's latched picture stands down under it — `StrokeCanvasView.presentHeldEdit`).
        let frozen = vectorCanvas?.freezeDisplay(referenceIDs: references,
                                                replacing: shown.elements, rewriting: shown.rewriting,
                                                unsuppressing: shown.rewriting)
        guard let size = vectorCanvas?.size ?? pixelSnapshot?.size else { return nil }
        return CelContentPicture(size: size, window: window, backing: pixelSnapshot, ink: frozen.map { .ordinary(source: $0, elements: shown.elements, rewriting: shown.rewriting) })
    }

    func presentation(placement: CelContentPlacement) -> CelContentPicture.RenderedWindow? {
        if let liquify { return liquify.placement == placement ? liquify.picture : nil }
        return contentPicture()?.rendered(placement: placement, scale: previewScale)
    }

    @discardableResult
    func drawWindow(into cg: CGContext, placement: CelContentPlacement = .identity) -> CGRect? {
        guard let picture = presentation(placement: placement) else { return nil }
        picture.image.draw(at: .zero)
        return picture.window
    }

    func replacementFootprint(placement: CelContentPlacement) -> CGPath {
        if let liquify { return liquify.picture.footprint }
        return CelContentPicture.footprint(inkWindow: vectorCanvas == nil ? nil : window, inkPose: placement.ink,
            backingWindow: pixelSnapshot == nil ? nil : window,
            backingPose: placement.backing)
    }

    func displayedBounds(placement: CelContentPlacement) -> CGRect {
        replacementFootprint(placement: placement).boundingBoxOfPath
    }

    func displaySource(placement: CelContentPlacement, canvasSize: CGSize) -> (CGContext, CGRect) -> Bool {
        { cg, content in
            guard let picture = presentation(placement: placement) else { return false }
            picture.draw(into: cg, content: content, canvasSize: canvasSize)
            return true
        }
    }

    func picture() -> (elements: [VectorElement], rewriting: Set<UUID>) {
        (elements, rewriting)
    }
}


extension CanvasManager {

    /// **Opens a live edit on `vectorCanvas`'s cel** and lifts its picture into a held window the
    /// canvas draws. Writes nothing; publishes once, so the canvas cuts its live picture around the
    /// edit's host (`heldHostLayerIndices`) before the first tick needs it.
    ///
    /// `extreme` is the list at the control's furthest value — what sizes the window. A recolour or a
    /// fade changes no footprint, so it is the list found; a Size drag widens every stroke it reaches,
    /// and the window is cut once, for the widest the slider allows, because a window that grew with
    /// the drag would remake its surfaces mid-gesture and the picture would blink.
    ///
    /// **Whether the edit can be shown at all is a fact about the frame.** The window's picture is the
    /// cel's own ink in its own space, shown through the one pose the layer carries
    /// (`StrokeCanvasView.shownPose`) — exactly the live stroke's arrangement. Where an animation
    /// group's pose moves some of the cel's ink somewhere that pose does not, that picture would sit
    /// in the wrong place; the edit is then held with no window, the picture stays what it was, and
    /// the change lands when the artist lets go (`CanvasNotice.Kind.editShownOnRelease`).
    func beginElementEdit(layerID: UUID, celID: UUID, vectorCanvas: VectorCanvas,
                          elementsBefore: [VectorElement], rewriting: Set<UUID>,
                          extreme: [VectorElement]) -> ElementEditSession {
        beginElementEdits([ElementEditSpec(layerID: layerID, celID: celID, vectorCanvas: vectorCanvas,
                                           elementsBefore: elementsBefore, rewriting: rewriting,
                                           extreme: extreme)])[0]
    }

    /// **Opens one live edit across several cels** — a spanning Select's (TODO (15)): one session and one
    /// held window per cel, all lifted into the single hold the canvas reads (`HeldEdit.celContent`), so
    /// the first publish cuts the live picture around every host at once. A cel whose picture cannot be
    /// shown (`beginElementEdit`'s last paragraph) gets a session and no window; the others still do.
    func beginElementEdits(_ specs: [ElementEditSpec]) -> [ElementEditSession] {
        var windows: [LiveCelContentEdit] = []
        let sessions = specs.map { spec -> ElementEditSession in
            let session = ElementEditSession(layerID: spec.layerID, celID: spec.celID,
                                             vectorCanvas: spec.vectorCanvas,
                                             elementsBefore: spec.elementsBefore, rewriting: spec.rewriting)
            let window = spec.vectorCanvas.editWindow(replacingWith: spec.extreme, rewriting: spec.rewriting)
            guard !window.isEmpty, shownThroughOnePose(celID: spec.celID, in: spec.layerID,
                                                       elements: spec.elementsBefore) else { return session }
            let backing = layers.first { $0.id == spec.layerID }?.cels.first { $0.id == spec.celID }
                .flatMap(CelPixelSnapshot.init)
            windows.append(LiveCelContentEdit(layerID: spec.layerID, celID: spec.celID,
                                              vectorCanvas: spec.vectorCanvas, pixelSnapshot: backing,
                                              window: window, rewriting: spec.rewriting,
                                              elements: spec.elementsBefore))
            return session
        }
        if !windows.isEmpty { beginLiveEdit(.celContent(windows)) }
        return sessions
    }

    /// **One tick: `elements` is what the edit's window shows now.** Nothing is written and nothing is
    /// recorded; the canvas is told (`onHeldPictureMoved`) and that is the whole of a tick's cost to
    /// the main thread — no SwiftUI pass, no bake key, no new picture handed to Core Animation.
    func holdElementEdit(_ elements: [VectorElement], in edit: inout ElementEditSession) {
        var edits = [edit]
        holdElementEdits([edit.celID: elements], in: &edits)
        edit = edits[0]
    }

    /// **One tick across every cel of the edit** — `lists` is each cel's newest list, by cel id. All the
    /// windows move and the canvas is told once, so a tick over N layers costs one notification and not N.
    func holdElementEdits(_ lists: [UUID: [VectorElement]], in edits: inout [ElementEditSession]) {
        var windows = liveCelContentEdits
        var unshown = false
        for index in edits.indices {
            guard let elements = lists[edits[index].celID] else { continue }
            let first = !edits[index].applied
            edits[index].held = elements
            guard let at = windows.firstIndex(where: { $0.celID == edits[index].celID }) else {
                // No window to put it in (`beginElementEdits`): the artist is told once, on the first tick.
                unshown = unshown || first
                continue
            }
            windows[at].elements = elements
            windows[at].tick += 1
        }
        if unshown { raise(.editShownOnRelease) }
        guard !windows.isEmpty else { return }
        holdLiveEdit(.celContent(windows))
    }

    /// Closes the edit as **one undo step** from the list the artist found to `finalElements`, the list
    /// they let go of — the only write the edit makes. The seam is told the ids, so the repair is
    /// bounded by where each rewritten object was and will be rather than falling to the whole cel
    /// (`VectorCanvas.restoreElements(_:changedInk:rewriting:)`, PERFORMANCE.md §11.11f).
    ///
    /// The window is let go **after** the write, in the same turn: the host holds its last picture
    /// over the cel until a render of the new version lands, so the base is never on screen with the
    /// old colours in it.
    func recordElementEdit(_ edit: ElementEditSession, finalElements: [VectorElement],
                           label: HistoryActionLabel) {
        recordElementEdits([(edit, finalElements)], label: label)
    }

    /// **Every cel's write, one undo step** — a spanning edit's lists land inside one compound step, so a
    /// single Undo puts every layer back.
    func recordElementEdits(_ edits: [(session: ElementEditSession, finalElements: [VectorElement])],
                            label: HistoryActionLabel) {
        withCompoundUndo(label: label) {
            for (edit, finalElements) in edits {
                edit.vectorCanvas.restoreElements(finalElements, changedInk: nil, rewriting: edit.rewriting)
                registerVectorElementsUndo(vectorCanvas: edit.vectorCanvas,
                                           oldElements: edit.elementsBefore, newElements: finalElements,
                                           layerID: edit.layerID, celID: edit.celID, label: label,
                                           swap: .rewritesInPlace(edit.rewriting))
                // The layer-panel thumbnail is a third thing, and `registerVectorElementsUndo` refreshes
                // it on the undo and redo sides but not on the initial apply.
                celContentChangedOutsideStroke(layerID: edit.layerID, celID: edit.celID)
            }
        }
        endLiveCelContentEdit()
    }

    /// Lets the window go and **records nothing**. The cel was never written, so the picture under the
    /// window is already the one the artist started from.
    func revertElementEdit(_ edit: ElementEditSession) {
        endLiveCelContentEdit()
    }

    func endLiveCelContentEdit() {
        guard !liveCelContentEdits.isEmpty else { return }
        endLiveEdit()
    }

    /// **Whether the cel's picture on this frame is the one pose's** — the cel at rest, or every
    /// element of it shown through the same map the layer is (`inkPose(forLayerID:)`).
    func shownThroughOnePose(celID: UUID, in layerID: UUID, elements: [VectorElement]) -> Bool {
        guard let layerIndex = layers.firstIndex(where: { $0.id == layerID }) else { return false }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        guard let shown = displayedCel(inLayer: layerIndex, atFrame: currentFrame, in: walk),
              layers[layerIndex].cels[shown.index].id == celID else { return false }
        let maps = Self.poseMaps(elements, of: layers[layerIndex].cels[shown.index],
                                showing: shown.frame, inheriting: shown.inheritedPose)
        if maps.isEmpty { return true }
        guard maps.count == elements.count,
              let layerPose = inkPose(ofLayerAt: layerIndex, showing: shown.frame,
                                     inheriting: shown.inheritedPose) else { return false }
        return maps.values.allSatisfy { $0 == layerPose }
    }
}
