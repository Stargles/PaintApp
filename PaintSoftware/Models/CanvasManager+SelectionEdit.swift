import SwiftUI

// MARK: - The tool, in the model — TODO (42)
//
// > *"i plan to replace the change color of selection into a better tool where you can also change
// > the brush type, size, etc. of the strokes inside the selection. The color changer also shouldnt
// > be the current selected color, but instead show the color picker menu defaulting to the current
// > color. all changes able to be seen live in the drawing."* — owner.
//
// Four arms, one seam. Colour, Size and Opacity are the three controls below; Brush is
// `applyBrushToSelection` (BRUSH.md §2.10), which was the half that shipped first and is one press
// rather than a drag, so it needs none of the session machinery here. Every arm rewrites the elements
// the loop caught **in place, under their own ids**, through `VectorCanvas.restoreElements
// (_:changedInk:rewriting:)` — TODO (41)'s last box, PERFORMANCE.md §11.11f — so one tick costs the
// selection's own rectangle rather than the cel. That is the whole of what makes "seen live" true at
// the owner's density: a whole-cel re-walk was ~142 ms there and 745 ms at 1,000 strokes, and a slider
// driving one was unusable.
//
// **Preview, then commit — a drag is one undo step, and a tick is not.** `beginSelectionEdit` resolves
// the loop once (the pull-back, the split under Cut, the caught set) and records nothing;
// `previewSelectionEdit` rewrites and re-renders on every tick and records nothing; `commitSelectionEdit`
// registers the one step from the list the artist started with to the list they let go of, or puts
// the first list back when the drag ended where it began. `cancelSelectionEdit` puts it back
// unconditionally and is what a cleared selection or an undo press mid-drag reaches. The shape is the
// text session's (`commitTextToVector`: *"one undo step for the whole session, whatever happened
// inside it"*) and the value layer's colour swatch (`valueLayerColour`), which brackets its popover's
// lifetime rather than its writes for exactly this reason. What the drag shares with the gradient
// panel — the snapshot, the in-place write, the one step, the revert — is `ElementEditSession`.

/// What one of the three controls writes.
///
/// A value rather than three methods, so the session can be asked "did the artist's drag change
/// anything" in one place (`SelectionEditKind.current(of:)`) and the rewrite rule for every element
/// kind lives beside it rather than being copied into a colour arm, a size arm and an opacity arm.
enum SelectionEditValue: Equatable {
    /// The picked colour. **Its alpha is ignored**: only the hue travels and the element's own alpha
    /// stays (owner, 2026-08-28 — a faint stroke stays faint), and the Opacity control beside it is
    /// the one door to that. The picker the Select panel raises is built with `supportsOpacity: false`
    /// so it cannot even show a slider for a channel this discards.
    case color(CodableColor)
    /// An absolute width in canvas points — `VectorStroke.size`, the same number the brush's own
    /// Size slider wrote when the stroke was drawn, on the same 1…50 range. Absolute rather than a
    /// multiplier because the control shows the strokes' *current* size and the artist drags it to a
    /// new one, exactly as the colour swatch shows the current colour; a multiplier would read
    /// "×1.5" beside a Size slider that reads "12 pt", and after one tick the number shown would be
    /// true of no stroke.
    case size(CGFloat)
    /// `VectorStroke.opacity` / `VectorFillElement.opacity` / `TextRecipe.opacity` — the field the
    /// brush's Opacity slider wrote at draw time, 0…1. The colour's own alpha is not touched, for the
    /// reason `.color` gives read the other way round: one control, one field.
    case opacity(Double)

    var kind: SelectionEditKind {
        switch self {
        case .color: return .color
        case .size: return .size
        case .opacity: return .opacity
        }
    }
}

/// Which of the three controls a session belongs to.
enum SelectionEditKind: Equatable {
    case color, size, opacity

    /// The Size slider's range, in canvas points — one number for the control and for the window the
    /// edit's picture is cut to (`widest`).
    static let sizeRange: ClosedRange<Double> = 1...50

    /// **The value at which this control reaches furthest from where the elements are now**, or nil
    /// when no value of it moves ink — a colour or a fade repaints the footprint it already had. What
    /// sizes the window of a live edit (`CanvasManager.beginElementEdit`), which is cut once for the
    /// whole drag.
    var widest: SelectionEditValue? {
        self == .size ? .size(CGFloat(Self.sizeRange.upperBound)) : nil
    }

    /// The one undo step a drag becomes, named for the artist.
    var label: HistoryActionLabel {
        switch self {
        case .color: return .recolorSelection
        case .size: return .resizeSelectionStrokes
        case .opacity: return .changeSelectionOpacity
        }
    }

    /// **What `element` currently holds for this control, or nil when the control does not reach
    /// this kind of element.** The comparison operand for "did anything change", and the tally
    /// operand for the readout's "most common".
    ///
    /// The per-kind table, and it is the whole of the no-op rule the tests pin:
    ///
    /// | | paint stroke | erase stroke | fill | text | image / video |
    /// |---|---|---|---|---|---|
    /// | Colour | yes | **no** | solid only | yes | no |
    /// | Size | yes | yes | no | no | no |
    /// | Opacity | yes | yes | yes | yes | no |
    ///
    /// The Colour row is not a table of its own: it is `VectorElement.colours` having exactly one
    /// entry, so a new element kind decides there and this follows. An `.erase` stroke takes no
    /// colour because `.destinationOut` reads only alpha, so recolouring one changes no pixel and
    /// would be an undo step that lies (`applyBrushToSelection`'s doc carries the same argument for
    /// why it *does* re-point one — the hole's shape is visible). It takes a size and an opacity for
    /// that reason: both change the hole. A gradient fill takes no
    /// colour here either: its two colours are edited as a pair in the gradient panel
    /// (`CanvasManager.editSelectedObject(_:)`), and one hue written over both would flatten it. A placed
    /// image and a video frame take nothing from any of the three — neither has a colour field, a width, or an opacity,
    /// and tinting or fading a photograph is an effect (`Effect`), not a recolour.
    func current(of element: VectorElement) -> SelectionEditValue? {
        switch (self, element) {
        case (.color, _):
            return Self.soleColour(of: element).map { .color(Self.hue(of: $0)) }
        case (.size, .stroke(let stroke)):
            return .size(stroke.size)
        case (.opacity, .stroke(let stroke)):
            return .opacity(stroke.opacity)
        case (.opacity, .fill(let fill)):
            return .opacity(fill.opacity)
        case (.opacity, .text(let text)):
            return .opacity(text.recipe.opacity)
        case (.size, .fill), (.size, .text), (.size, .image), (.size, .video), (.size, .stream),
             (.opacity, .image), (.opacity, .video), (.opacity, .stream):
            return nil
        }
    }

    /// `element` with this control's field set to `value`, or nil when the control does not reach
    /// this kind — the same table as `current(of:)`, written from the other side.
    ///
    /// **Replace the field and touch nothing else.** `recolorSelection` established the pattern for
    /// colour — keep `existing.alpha`, write the RGB triple — and the two newer arms follow it: a
    /// size write leaves the samples, the lattice and the brush alone, which is also what lets
    /// `VectorCanvas.rewrittenInk` bound the new half off the stroke's centre line at the new width
    /// rather than falling to the cel.
    static func rewritten(_ element: VectorElement, to value: SelectionEditValue) -> VectorElement? {
        switch (value, element) {
        case (.color(let picked), _):
            guard soleColour(of: element) != nil else { return nil }
            return element.mappingColours { Self.recoloured($0, to: picked) }
        case (.size(let size), .stroke(var stroke)):
            if var placement = stroke.placement {
                placement.restSize = stroke.size > 0 ? placement.restSize * size / stroke.size : size
                stroke.placement = placement
            }
            if var walk = stroke.restWalk {
                walk.size = stroke.size > 0 ? walk.size * size / stroke.size : size
                stroke.restWalk = walk
            }
            stroke.size = size
            return .stroke(stroke)
        case (.opacity(let opacity), .stroke(var stroke)):
            stroke.opacity = opacity
            return .stroke(stroke)
        case (.opacity(let opacity), .fill(var fill)):
            fill.opacity = opacity
            return .fill(fill)
        case (.opacity(let opacity), .text(var text)):
            text.recipe.opacity = opacity
            return .text(text)
        case (.size, .fill), (.size, .text), (.size, .image), (.size, .video), (.size, .stream),
             (.opacity, .image), (.opacity, .video), (.opacity, .stream):
            return nil
        }
    }

    /// **The colour the Colour control reads and writes: the one an element has, when it has exactly
    /// one** (`VectorElement.colours`). A gradient has two, which the gradient panel edits as a pair,
    /// and one hue written over both would flatten it; an eraser stroke and a picture have none.
    private static func soleColour(of element: VectorElement) -> CodableColor? {
        let colours = element.colours
        return colours.count == 1 ? colours[0] : nil
    }

    /// The colour with its alpha pinned at 1 — what a colour *comparison* and a colour *tally* are
    /// about, since the alpha is the element's own and never travels.
    static func hue(of color: CodableColor) -> CodableColor {
        CodableColor(red: color.red, green: color.green, blue: color.blue, alpha: 1)
    }

    /// The element's own alpha kept, the hue replaced — the 2026-08-28 ruling.
    private static func recoloured(_ existing: CodableColor, to picked: CodableColor) -> CodableColor {
        CodableColor(red: picked.red, green: picked.green, blue: picked.blue, alpha: existing.alpha)
    }
}

/// **What the loop has caught, as the three controls show it** — each field the most common value
/// among the caught elements the control reaches, and whether the caught elements disagree.
///
/// "Most common" rather than the first, the mean or nothing: the swatch has to *default to the
/// current colour* (the owner's words), and a loop around two black lines and one red one is a loop
/// around black ink with an exception, which is what a picker should open on. When they disagree the
/// control says **Mixed** beside the value it opens on, so the artist knows the first tick will make
/// them agree. Ties go to whichever value the display list reaches first, which is deterministic and
/// otherwise arbitrary.
///
/// A nil field means the loop caught nothing that control reaches — a loop around a photograph has
/// no colour to default to — and the control is dimmed rather than shown at a made-up value.
struct SelectionStyle: Equatable {
    var color: CodableColor?
    var colorIsMixed = false
    var size: CGFloat?
    var sizeIsMixed = false
    var opacity: Double?
    var opacityIsMixed = false
    /// **The object each of the Select panel's Edit entries would open** — for every kind with an
    /// editor of its own, the topmost caught element of that kind. A kind the loop caught none of is
    /// absent, and its entry is then not offered.
    var editableObjects: [EditableKind: UUID] = [:]

    /// The kinds the loop caught an editable object of, in the order the entries stand in the panel.
    var editableKinds: [EditableKind] { EditableKind.allCases.filter { editableObjects[$0] != nil } }

    /// Nothing to show: no selection, the wrong kind of cel, or a derived frame.
    static let unavailable = SelectionStyle()

    /// The tally over `elements` restricted to `caught`, with an open session's live value laid over
    /// the field it is dragging — during a drag every caught element the control reaches already
    /// holds that value, so the tally would say the same thing at the cost of a walk.
    static func of(_ elements: [VectorElement], caught: Set<UUID>,
                   overriding live: SelectionEditValue? = nil) -> SelectionStyle {
        of([(elements, caught)], overriding: live)
    }

    /// The same tally over several cels' lists — a spanning Select's readout (TODO (15)): "most common"
    /// and "Mixed" are asked of everything the loop caught, on every taken layer.
    static func of(_ cels: [(elements: [VectorElement], caught: Set<UUID>)],
                   overriding live: SelectionEditValue? = nil) -> SelectionStyle {
        var colours: [CodableColor: Int] = [:], colourOrder: [CodableColor] = []
        var sizes: [CGFloat: Int] = [:], sizeOrder: [CGFloat] = []
        var opacities: [Double: Int] = [:], opacityOrder: [Double] = []
        for (elements, caught) in cels {
            for element in elements where caught.contains(element.id) {
                if case .color(let colour)? = SelectionEditKind.color.current(of: element) {
                    if colours.updateValue((colours[colour] ?? 0) + 1, forKey: colour) == nil { colourOrder.append(colour) }
                }
                if case .size(let size)? = SelectionEditKind.size.current(of: element) {
                    if sizes.updateValue((sizes[size] ?? 0) + 1, forKey: size) == nil { sizeOrder.append(size) }
                }
                if case .opacity(let opacity)? = SelectionEditKind.opacity.current(of: element) {
                    if opacities.updateValue((opacities[opacity] ?? 0) + 1, forKey: opacity) == nil { opacityOrder.append(opacity) }
                }
            }
        }
        /// The most common value, ties to the first in display order — `max(by:)` replaces its
        /// candidate only on a strictly greater count, so walking `order` keeps the earliest of equals.
        func mode<T: Hashable>(_ counts: [T: Int], _ order: [T]) -> (T?, Bool) {
            guard !order.isEmpty else { return (nil, false) }
            let best = order.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) }
            return (best, order.count > 1)
        }
        var style = SelectionStyle()
        // Display order runs bottom to top, so the last of a kind is the one on top — the one the
        // artist sees, and so the one they meant when a loop catches two text boxes or two gradients.
        for (elements, caught) in cels {
            for element in elements where caught.contains(element.id) {
                if let kind = EditableKind(element) { style.editableObjects[kind] = element.id }
            }
        }
        (style.color, style.colorIsMixed) = mode(colours, colourOrder)
        (style.size, style.sizeIsMixed) = mode(sizes, sizeOrder)
        (style.opacity, style.opacityIsMixed) = mode(opacities, opacityOrder)
        switch live {
        case .color(let colour)?:
            if style.color != nil { style.color = SelectionEditKind.hue(of: colour); style.colorIsMixed = false }
        case .size(let size)?:
            if style.size != nil { style.size = size; style.sizeIsMixed = false }
        case .opacity(let opacity)?:
            if style.opacity != nil { style.opacity = opacity; style.opacityIsMixed = false }
        case nil:
            break
        }
        return style
    }
}

/// **A kind of object that has an editor of its own**, as the Select panel's Edit entries name it.
///
/// One entry per kind (`CanvasManager.editSelectedObject(_:)`) — TODO (116)'s Edit Text and TODO
/// (128)'s Edit Gradient — so a loop that catches both offers both, side by side, and the artist
/// chooses by the button rather than by what happens to be on top. The next kind with an editor joins
/// the enum and its entry follows.
enum EditableKind: CaseIterable, Hashable {
    case text
    case gradient

    /// The element's editable kind, or nil for ink, flat fills and placed pictures.
    init?(_ element: VectorElement) {
        switch element {
        case .text: self = .text
        case .fill(let fill) where fill.gradient != nil: self = .gradient
        case .fill, .stroke, .image, .video, .stream: return nil
        }
    }

    /// The entry's icon.
    var systemImage: String {
        switch self {
        case .text: return "textformat"
        case .gradient: return "square.lefthalf.filled"
        }
    }

    /// The entry's label.
    var title: String {
        switch self {
        case .text: return "Edit Text"
        case .gradient: return "Edit Gradient"
        }
    }

    /// The entry's accessibility identifier.
    var identifier: String {
        switch self {
        case .text: return "selectPanel.editTextButton"
        case .gradient: return "selectPanel.editGradientButton"
        }
    }

    /// The panel the editor is raised in. A gradient's is a card keyed on its own session
    /// (`CanvasManager.gradientEdit`) rather than on an `ActivePanel` case, so it asks for none — the
    /// Select panel steps aside and the card takes the dock.
    var panel: ActivePanel {
        switch self {
        case .text: return .text
        case .gradient: return .none
        }
    }
}

extension CodableColor: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(red); hasher.combine(green); hasher.combine(blue); hasher.combine(alpha)
    }
}

/// The memo behind `CanvasManager.selectionStyle` — `SelectionAnimationGroupMemo`'s shape, for its
/// reason: the tally needs the loop pulled back and a containment test per element, which is fine
/// once per edit and not once per SwiftUI body pass.
struct SelectionStyleMemo: Equatable {
    /// What one taken cel contributes to the answer: the cel, its list's version and the pose that
    /// pulls the loop back onto it.
    struct Part: Equatable {
        var layerID: UUID
        var celID: UUID
        var vectorVersion: Int
        /// The resolved channels and inherited pose used by the loop's pull-back, not stored ink.
        var poseChannels: [String: [CGFloat]]
        var inheritedPose: [CGFloat]?
    }

    var pathObject: ObjectIdentifier
    var bounds: CGRect
    var frame: Int
    var parts: [Part]
    var membership: LassoMembership
    var answer: SelectionStyle

    func matches(_ key: SelectionStyleMemo) -> Bool {
        pathObject == key.pathObject && bounds == key.bounds && frame == key.frame
            && parts == key.parts && membership == key.membership
    }
}

/// One taken cel's share of a drag: the cel's session, the list every tick rewrites *from* and the
/// ids the loop caught on it.
struct SelectionEditCel {
    /// The cel, the list as the artist found it and the ids a tick may rewrite — the part this drag
    /// shares with the gradient panel (`ElementEditSession`).
    var edit: ElementEditSession
    /// The list every tick rewrites *from*: `edit.elementsBefore` under Enclosed and Touching, and the
    /// split list under Cut, whose inside pieces are the caught set. Rewriting from here rather than
    /// from the canvas's current list is what makes a tick idempotent — dragging back to the start
    /// value gives exactly this list back, field for field.
    let working: [VectorElement]

    /// The ids a tick may rewrite — over-declared on purpose: it includes the caught elements the
    /// control does not reach, which cost their own footprint of repair and can never draw a wrong
    /// picture.
    var caught: Set<UUID> { edit.rewriting }
}

/// **One drag, from the first tick to the commit.** Built by `beginSelectionEdit`, rewritten by every
/// `previewSelectionEdit`, closed by `commitSelectionEdit` or `cancelSelectionEdit`. One cel in the
/// ordinary case; with "All Layers" on (TODO (15)), one for every taken vector cel — ticked together and
/// committed as one undo step.
struct SelectionEditSession {
    let kind: SelectionEditKind
    var cels: [SelectionEditCel]
    /// Whether the drag belongs to no one layer: it ends with the frame, not with the active cel.
    let spansLayers: Bool
    /// The last value previewed, laid over the readout while the drag is live.
    var value: SelectionEditValue?

    /// How many elements the loop caught, over every cel.
    var caughtCount: Int { cels.reduce(0) { $0 + $1.caught.count } }
}

extension CanvasManager {

    // MARK: - Availability

    /// Why Colour, Size and Opacity are off on the active cel, or nil when they are on. Shown in the
    /// Select panel in the artist's terms rather than the band going quietly grey — the rule and the
    /// voice of `applyBrushUnavailableReason` beside it, which refuses on exactly the same cels.
    ///
    /// **Pixel layers are out of scope** (owner, 2026-08-28): every arm rewrites a stored *field* on
    /// an element, and a raster cel has pixels and no elements. **An in-between refuses** for
    /// `CanvasManager.toggleMove`'s reason: an interpolated cel's frame is derived, so the write would
    /// land on a `VectorCanvas` the displayed image is not computed from.
    ///
    /// Says nothing about whether a selection exists: the whole band is already disabled without one
    /// (`SelectPanel.hasSelection`), so folding that in would put two captions on screen saying the
    /// same thing.
    var selectionEditUnavailableReason: String? {
        editUnavailableReason(vectorOnly: "Colour, Size and Opacity work on vector layers only.",
                              inBetween: "Colour, Size and Opacity can't edit an in-between frame.")
    }

    /// **The one rule both the Colour/Size/Opacity band and Apply Brush refuse by**, in each one's own
    /// words: the cels they rewrite are vector, and none of them is a generated in-between. Without
    /// "All Layers" that is the active layer's shown cel; with it (TODO (15)) it is every taken layer's
    /// — raster layers in the set are simply not reached, so a loop over a raster and a vector layer
    /// is still an edit of the vector one, and a loop that takes no vector layer refuses.
    func editUnavailableReason(vectorOnly: String, inBetween: String) -> String? {
        guard layers.indices.contains(currentLayerIndex) else { return nil }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        let shown: [SelectionTarget]
        if selectionSpansLayers {
            guard let selection else { return nil }
            shown = selectionTargets(actedOnBy: selection, in: walk)
        } else {
            shown = displayedCel(inLayer: currentLayerIndex, atFrame: currentFrame, in: walk)
                .map { [SelectionTarget(layerIndex: currentLayerIndex, shown: $0)] } ?? []
        }
        let vectors = shown.filter { vectorCel(of: $0) != nil }
        if vectors.isEmpty { return vectorOnly }
        if vectors.contains(where: { layers[$0.layerIndex].cels[$0.shown.index].interpolation != nil }) {
            return inBetween
        }
        return nil
    }

    private func vectorCel(of target: SelectionTarget) -> Cel? {
        let cel = layers[target.layerIndex].cels[target.shown.index]
        return layers[target.layerIndex].kind == .vector && cel.vector != nil ? cel : nil
    }

    /// **The cels the Colour, Size, Opacity and Brush edits rewrite**, bottom to top: the vector cels
    /// `selection` acts on (`selectionTargets`), or none at all when any of them is a generated
    /// in-between — the edit refuses whole, as Clear and the folder Move do. Raster cels in a spanning
    /// set are untouched by these vector styles.
    func selectionEditTargets(actedOnBy selection: Selection, in walk: RenderWalk) -> [SelectionTarget] {
        let targets = selectionTargets(actedOnBy: selection, in: walk).filter { vectorCel(of: $0) != nil }
        guard targets.allSatisfy({ layers[$0.layerIndex].cels[$0.shown.index].interpolation == nil }) else { return [] }
        return targets
    }

    // MARK: - What the loop caught on one cel

    /// What the loop caught on one cel — the list found, the list a tick rewrites from and the ids.
    struct SelectionCatch {
        let layerID: UUID
        let celID: UUID
        let vector: VectorCanvas
        let elementsBefore: [VectorElement]
        let working: [VectorElement]
        let caught: Set<UUID>
    }

    enum SelectionCatchResult {
        case caught(SelectionCatch)
        /// Enclosed catching nothing in a loop full of ink (§5.24): says so, once, if nothing else did.
        case caughtNothing(VectorCanvas, LassoLoops)
        /// Bare paper: silent, as a lift's is.
        case barePaper
    }

    /// Resolves the loop on `target` under the rule the artist picked: the pull-back (LASSO_MOVE.md
    /// §5.27 — a lasso means what it means on screen, including on a frame where a pose channel shows
    /// the drawing somewhere other than where it is stored), the split under Cut, and the caught set.
    /// Membership is the selection's with no exception (§5.26), read through the same two doors every
    /// consumer reads it through: the splitter under Cut, whose `insideIDs` is the caught set, and the
    /// classifier under Enclosed and Touching.
    func resolveSelectionCatch(_ selection: Selection, on target: SelectionTarget) -> SelectionCatchResult {
        let layer = layers[target.layerIndex]
        let cel = layer.cels[target.shown.index]
        guard let vector = cel.vector else { return .barePaper }
        let elementsBefore = vector.elements
        let loops = CanvasManager.lassoLoops(
            of: selection,
            posedBy: Self.poseMaps(elementsBefore, of: cel, showing: target.shown.frame,
                                   inheriting: target.shown.inheritedPose))
        let membership = selectionMembership
        if membership.cutsAtTheBoundary {
            // Nil is bare paper — Cut catches everything Touching does for strokes and fills, so it
            // cannot reach §5.24's case.
            guard let split = vector.splitForLassoMove(insideLoops: loops, membership: membership) else {
                return .barePaper
            }
            return .caught(SelectionCatch(layerID: layer.id, celID: cel.id, vector: vector,
                                          elementsBefore: elementsBefore, working: split.elements,
                                          caught: split.insideIDs))
        }
        let caught = vector.elementIDs(insideLoops: loops, membership: membership)
        guard !caught.isEmpty else { return .caughtNothing(vector, loops) }
        return .caught(SelectionCatch(layerID: layer.id, celID: cel.id, vector: vector,
                                      elementsBefore: elementsBefore, working: elementsBefore, caught: caught))
    }

    /// Every taken cel's catch, bottom to top. When no cel caught anything and one was a loop full of ink
    /// the rule missed, the artist is told (§5.24), once — a button that does nothing and says nothing
    /// reads as broken.
    func resolveSelectionCatches(_ selection: Selection, on targets: [SelectionTarget]) -> [SelectionCatch] {
        var catches: [SelectionCatch] = []
        var missed: [(VectorCanvas, LassoLoops)] = []
        for target in targets {
            switch resolveSelectionCatch(selection, on: target) {
            case .caught(let caught): catches.append(caught)
            case .caughtNothing(let vector, let loops): missed.append((vector, loops))
            case .barePaper: break
            }
        }
        if catches.isEmpty, let (vector, loops) = missed.first {
            noteALassoThatCaughtNothing(vector: vector, loops: loops)
        }
        return catches
    }

    // MARK: - The readout

    /// What the three controls show — the selection's own values, or the live one mid-drag.
    ///
    /// **During a session the tally is over the session's own lists and touches no geometry**: the
    /// caught sets are already resolved, and every tick bumps the canvas's version, so a memo keyed on
    /// it would recompute the containment pass on every body pass of the drag. Outside a session the
    /// answer is memoized on everything it can depend on, exactly as `selectionAnimationGroup` is.
    ///
    /// **The cheap classifier, never the splitter** — that property's rule, for its reason: under Cut
    /// a straddling stroke's inside piece inherits its parent's colour, size and opacity, so the
    /// parent's values *are* the answer for the piece that will be edited, and a readout that cut
    /// geometry to draw a swatch would be a side effect in a getter.
    var selectionStyle: SelectionStyle {
        if let session = selectionEdit {
            return SelectionStyle.of(session.cels.map { ($0.working, $0.caught) }, overriding: session.value)
        }
        guard layers.indices.contains(currentLayerIndex), let selection else { return .unavailable }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        let targets = selectionEditTargets(actedOnBy: selection, in: walk)
        guard !targets.isEmpty else { return .unavailable }

        let parts = targets.map { target -> SelectionStyleMemo.Part in
            let cel = layers[target.layerIndex].cels[target.shown.index]
            let mappings = Self.poseMappings(cel.transformTracks, atCelLocalFrame: target.shown.frame - cel.startFrame)
            return SelectionStyleMemo.Part(
                layerID: layers[target.layerIndex].id, celID: cel.id, vectorVersion: cel.vector?.version ?? 0,
                poseChannels: Dictionary(uniqueKeysWithValues: mappings.map { ($0.0.id, $0.1.encoded) }),
                inheritedPose: target.shown.inheritedPose?.encoded)
        }
        let key = SelectionStyleMemo(
            pathObject: ObjectIdentifier(selection.path), bounds: selection.bounds,
            frame: currentFrame, parts: parts, membership: selectionMembership, answer: .unavailable)
        if let memo = selectionStyleMemo, memo.matches(key) { return memo.answer }

        let cels = targets.compactMap { target -> (elements: [VectorElement], caught: Set<UUID>)? in
            let cel = layers[target.layerIndex].cels[target.shown.index]
            guard let vector = cel.vector else { return nil }
            let mappings = Self.poseMappings(cel.transformTracks, atCelLocalFrame: target.shown.frame - cel.startFrame)
            let elements = vector.elements
            let loops = CanvasManager.lassoLoops(
                of: selection,
                posedBy: Self.poseMaps(elements, through: mappings, inheriting: target.shown.inheritedPose))
            return (elements, vector.elementIDs(insideLoops: loops, membership: selectionMembership))
        }
        let answer = SelectionStyle.of(cels)
        var stored = key
        stored.answer = answer
        selectionStyleMemo = stored
        return answer
    }

    // MARK: - The session

    /// Opens a drag on the selection: resolves the loop under the rule the artist picked on every cel it
    /// edits (`resolveSelectionCatch`), remembers each list as it stands and lifts the caught elements'
    /// picture into a held window per cel (`beginElementEdits`). **Writes nothing and records nothing** —
    /// a session that is opened and closed untouched leaves no trace in the document, which is what a
    /// picker opened to *look* at the current colour must cost.
    ///
    /// Enclosed catching nothing in a loop full of ink says so (§5.24) and refuses; bare paper refuses
    /// silently.
    ///
    /// - Returns: whether a session is open for `kind` when this returns. A session already open for
    ///   the same control is reused rather than restarted — `previewSelectionEdit` begins one on the
    ///   first tick when the control's own touch-down did not, and the touch-down's call then lands
    ///   here. A session open for a *different* control is committed first: its drag is over.
    @discardableResult
    func beginSelectionEdit(_ kind: SelectionEditKind) -> Bool {
        if let open = selectionEdit {
            if open.kind == kind { return true }
            commitSelectionEdit()
        }
        let requested = selection
        // `commitAllInteractiveState`, not `beginCanvasEdit`, for `applyBrushToSelection`'s reason: a
        // selection outlives a Move lift, and a float still up would bake its own old values over
        // the top of every tick.
        guard commitAllInteractiveState() else { return false }
        guard layers.indices.contains(currentLayerIndex), let selection = requested else { return false }
        let walk = renderTreeAndPoses(atFrame: currentFrame)
        let catches = resolveSelectionCatches(selection, on: selectionEditTargets(actedOnBy: selection, in: walk))
        guard !catches.isEmpty else { return false }
        // The list at the control's furthest value, which sizes the window the drag's picture is cut
        // to — the list found for a recolour or a fade, whose footprint no value moves.
        let specs = catches.map { found -> ElementEditSpec in
            var extreme = found.working
            if let widest = kind.widest {
                for (index, element) in found.working.enumerated() where found.caught.contains(element.id) {
                    if let rewritten = SelectionEditKind.rewritten(element, to: widest) { extreme[index] = rewritten }
                }
            }
            return ElementEditSpec(layerID: found.layerID, celID: found.celID, vectorCanvas: found.vector,
                                   elementsBefore: found.elementsBefore, rewriting: found.caught, extreme: extreme)
        }
        selectionEdit = SelectionEditSession(
            kind: kind,
            cels: zip(beginElementEdits(specs), catches).map { SelectionEditCel(edit: $0, working: $1.working) },
            spansLayers: selectionSpansLayers)
        return true
    }

    /// One tick: every caught element the control reaches, on every cel, takes `value`, and the edit's
    /// windows show the result. **The document is not written and no undo entry is made** — a tick is a
    /// held picture (`holdElementEdits`), and the lift is the commit.
    ///
    /// Begins a session when none is open — a slider's first value write can land before its
    /// `onEditingChanged(true)`, and a tick with nowhere to go would be a control that moved and drew
    /// nothing, CLAUDE.md's "a refusal with no notice".
    ///
    /// **Rewrites from `working`, never from the canvas's current list**, so a tick is a function of
    /// the value alone and not of the ticks before it: dragging Size to 30 and back to 12 leaves every
    /// stroke at exactly the size it started with, bit for bit. A first tick that changes nothing —
    /// the picker opened on the selection's own colour, the slider grabbed without moving — holds
    /// nothing, so no picture is asked for; once a tick has been held every later one is, because the
    /// window shows the *previous* tick's values and the one that puts them back is as real an edit
    /// as the one that took them away.
    func previewSelectionEdit(_ value: SelectionEditValue) {
        guard beginSelectionEdit(value.kind), var session = selectionEdit else { return }
        var lists: [UUID: [VectorElement]] = [:]
        var changed = 0
        for cel in session.cels {
            var newElements = cel.working
            for (index, element) in cel.working.enumerated() where cel.caught.contains(element.id) {
                guard let rewritten = SelectionEditKind.rewritten(element, to: value) else { continue }
                if session.kind.current(of: element) != session.kind.current(of: rewritten) { changed += 1 }
                newElements[index] = rewritten
            }
            lists[cel.edit.celID] = newElements
        }
        session.value = value
        guard changed > 0 || session.cels.contains(where: { $0.edit.applied }) else {
            selectionEdit = session
            return
        }
        var edits = session.cels.map(\.edit)
        holdElementEdits(lists, in: &edits)
        for (index, edit) in edits.enumerated() { session.cels[index].edit = edit }
        selectionEdit = session
    }

    /// Closes the drag as **one undo step** — across every cel, one — from the lists the artist started
    /// with to the lists they let go of; or, when the drag ended where it began, lets the windows go and
    /// records nothing, which under Cut also throws the split away. A cel whose own fields did not change
    /// (a loop's eraser strokes under Colour) is not written.
    ///
    /// - Returns: whether a step was recorded.
    @discardableResult
    func commitSelectionEdit() -> Bool {
        guard let session = selectionEdit else { return false }
        selectionEdit = nil
        // "Changed" is asked of the fields, not of the lists: under Cut the lists differ by the split
        // alone, and a split nobody's tick coloured, widened or faded is not an edit the artist made.
        let finals = session.cels.compactMap { cel -> (session: ElementEditSession, finalElements: [VectorElement])? in
            guard let final = cel.edit.held else { return nil }
            var before: [UUID: SelectionEditValue] = [:]
            for element in cel.working where cel.caught.contains(element.id) {
                if let value = session.kind.current(of: element) { before[element.id] = value }
            }
            let changed = final.contains { element in
                guard let was = before[element.id] else { return false }
                return session.kind.current(of: element) != was
            }
            return changed ? (cel.edit, final) : nil
        }
        guard !finals.isEmpty else {
            revertElementEdit(session.cels[0].edit)
            return false
        }
        // Every tick put each caught element back at its own index under its own id — these are the
        // ids. Under Cut the split's pieces arrive under fresh ids, which the same seam bounds by id
        // difference.
        recordElementEdits(finals, label: session.kind.label)
        return true
    }

    /// Throws the drag away: the windows go and **nothing is recorded** — the document was never
    /// written, so the lists the artist started with are still there.
    /// Reached when the selection is cleared mid-drag (`selection`'s `didSet`) and when undo is pressed
    /// mid-drag (`finalizePendingGesturesForHistoryAction`), which is the fill's and the shape's rule
    /// for a gesture still under the finger: it is discarded, not stepped back from.
    func cancelSelectionEdit() {
        guard let session = selectionEdit else { return }
        selectionEdit = nil
        revertElementEdit(session.cels[0].edit)
    }

    // MARK: - One-shot

    /// The three-step session as one call — the shape a test drives and the shape a discrete control
    /// would take. Nothing in the Select panel calls it: every control there is a drag or a popover
    /// and brackets the session itself.
    ///
    /// - Returns: whether the document changed and a step was recorded.
    @discardableResult
    func applySelectionEdit(_ value: SelectionEditValue) -> Bool {
        guard beginSelectionEdit(value.kind) else { return false }
        previewSelectionEdit(value)
        return commitSelectionEdit()
    }

    /// Every stroke, fill and text object the selection caught takes `color`'s hue, keeping its own
    /// alpha, under the rule the artist picked in the Select panel — as one undo step.
    ///
    /// The colour is an argument. Until TODO (42) this read `brushColor` — the palette's current
    /// colour, applied silently — which the owner ruled against: *"The color changer also shouldnt be
    /// the current selected color, but instead show the color picker menu defaulting to the current
    /// color."* The Select panel's swatch is that picker, and it drives the session directly.
    @discardableResult
    func recolorSelection(to color: Color) -> Bool {
        let components = color.rgbaComponents
        return applySelectionEdit(.color(CodableColor(red: components.r, green: components.g,
                                                      blue: components.b, alpha: components.a)))
    }
}

extension CanvasManager {

    /// **The Select panel's Edit entries.** Opens the editor for the `kind` the loop caught — a text
    /// box's panel with its box on the canvas, or the gradient panel — on the topmost object of that
    /// kind, and leaves the loop where it is, since a live selection outlives the tool that made it.
    ///
    /// One function, dispatching on the kind, so the two cannot grow two doors that disagree about
    /// what "open it for editing" settles first (`beginEditingText` and `beginGradientEdit` both
    /// begin by settling whatever was pending).
    ///
    /// **An editor that opens takes the dock from the Select panel, and an open lasso goes with it** —
    /// TODO (188), the way a tool switch puts one down (LASSO_MOVE.md §5.29). Neither opener goes
    /// through `commitAllInteractiveState`, so the abandon is this door's own: left open, the corners
    /// would stay drawn under the editor and the next Undo would take one back instead of the editor's
    /// last edit.
    ///
    /// - Returns: whether the editor opened. False when the loop caught no object of that kind — the
    ///   entry is not offered then, so this is the model refusing in case a view asks anyway.
    @discardableResult
    func editSelectedObject(_ kind: EditableKind) -> Bool {
        guard let id = selectionStyle.editableObjects[kind] else { return false }
        let opened: Bool
        switch kind {
        case .text:
            // Text mode only once the session is open: it is what makes the overlay's box and the
            // panel mean anything, and an object that would not open has no use for either.
            opened = beginEditingText(elementID: id)
            if opened { enterTextMode() }
        case .gradient:
            opened = beginGradientEdit(elementID: id)
        }
        if opened { settleOpenLasso() }
        return opened
    }
}
