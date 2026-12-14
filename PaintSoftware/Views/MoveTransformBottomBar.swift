import SwiftUI

/// **The Move menu** — the bottom bar shown whenever anything is floating: a raster Move/Duplicate
/// piece *or* a lassoed vector region. Mirror horizontal/vertical, rotate 45° and 90° either way,
/// Reset, Duplicate, Clear, Done, and the Freeform/Uniform/Distort/Puppet mode picker. In Puppet, Done is the commit
/// button: it applies the bend and puts the piece down (owner, Dec 4, Q1). Procreate reference: the Transform
/// tool's bottom toolbar.
///
/// **It replaces the Select menu rather than sitting on top of it** (owner, 2026-08-22: *"when
/// moving, there should be an option menu on the bottom instead of still keeping the select menu"*).
/// The two used to dock at the same place and could both be up at once. `DrawingView` now suppresses
/// the Select panel's *presentation* for as long as `isAnyPieceFloating`, and deliberately does not
/// clear `activePanel` — so when the piece bakes, the Select menu comes straight back if Select is
/// still the artist's open panel, and they have not lost their place.
///
/// **No control here is allowed to be pressed and do nothing.** One can be unavailable, and it says
/// so rather than going quietly grey: Reset, when the piece is already sitting exactly where it was
/// picked up (`CanvasManager.canResetFloating`), and Center and 1:1, when the picture is already
/// centred or already at its own pixel size (`CanvasManager.canPlaceFloatedMedia`).
///
/// **Mirror and the mode picker were the other two until LASSO_MOVE.md §3 stage 3c.** Both refused a
/// lassoed piece carrying a **placed image**, whose whole placement was a `LayerTransform` — no flip,
/// and no second axis scale. The image stores its own shape now, so every kind mirrors and stretches,
/// and the two captions are gone rather than left as sentences nothing can raise.
///
/// **"What travels" is not here, and since 2026-09-02 that is the point rather than an omission**
/// (TODO item (23)). Membership — Enclosed / Cut / Touching — is a property of the *selection*, not
/// of this tool, so its picker lives in `SelectPanel` where Recolour and Clear can be read beside it.
/// The bar carried it from TODO item (20) until then, on the argument that the Select panel is
/// suppressed for exactly as long as a float is up; the owner ruled the other way, and the cost is
/// stated where it lands (`CanvasManager.setSelectionMembership`): the rule is chosen before the lift
/// rather than flipped during it.
///
/// **Text stopped being refused on 2026-08-27** (owner: *"I rule text should be able to be
/// transformed"*) and the placed image, the last kind either refusal named, on stage 3c. The picker
/// is live for every float there is.
///
/// **Distort shipped 2026-09-02 for a raster piece and 2026-09-06 for a lassoed drawing**, so the
/// caption slot has a second tenant rather than an empty one: `CanvasManager.distortUnavailableReason`
/// refuses a float carrying a placed image or a video — six numbers and a mirror bit where a
/// homography needs eight — and names the kind in the way. That is a refusal about one piece, where
/// the caption it replaced — `TransformMode.isImplemented`'s *"Coming soon"* — was a statement about
/// the whole mode.
struct MoveTransformBottomBar: View {
    @ObservedObject var canvasManager: CanvasManager

    /// One line under the picker, or none.
    ///
    /// **Stage 5 shipped Distort and this caption changed subject rather than going away.** It used
    /// to read *"Coming soon — acts like Uniform for now"* off `TransformMode.isImplemented`, which
    /// was true of every float; both are deleted. It then said a lassoed *drawing* was refused, which
    /// TODO item (12) made false. What is left is a refusal about one *kind* — a placed image or a
    /// video, which cannot hold a projective residue at all — and
    /// `CanvasManager.distortUnavailableReason` is where the sentence and the argument behind it live.
    ///
    /// **Puppet shares the slot** (TODO 12): a piece Puppet cannot bend — text, a picture or a video in it
    /// (owner, Dec 4, Q5), a raster layer, a transformation layer's pose — says so here, in the words of
    /// `CanvasManager.puppetUnavailableReason`, while Puppet is the picked mode. **So does Duplicate or Clear
    /// when it is off**, over a box that offers them.
    private var caption: String? {
        canvasManager.moveModeUnavailableReason
            ?? (canvasManager.floatHoldsDrawing ? canvasManager.floatDuplicateUnavailableReason : nil)
    }

    /// **Two rows, not four** — TODO item (49), the owner: *"too tall and obstructs your view. Make
    /// all of them wider and flatter."* The mode picker used to be a line of its own under the icons
    /// and the precision help a third line under its toggle; at `BottomDock.preferredWidth` the
    /// picker fits beside the icons and the help beside the switch, which is most of the height
    /// gone. Nothing was removed and no identifier moved.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                iconButton("arrow.left.and.right") {
                    canvasManager.mirrorFloating(horizontal: true)
                }
                .accessibilityLabel("Mirror Horizontal")
                .accessibilityIdentifier("moveBar.mirrorHorizontalButton")

                iconButton("arrow.up.and.down") {
                    canvasManager.mirrorFloating(horizontal: false)
                }
                .accessibilityLabel("Mirror Vertical")
                .accessibilityIdentifier("moveBar.mirrorVerticalButton")

                divider

                // ±1 eighth of a turn and ±2, left pair then right pair, so the two directions read
                // as two directions rather than as four unrelated icons.
                iconButton("rotate.left") { canvasManager.rotateFloating(eighths: -2) }
                    .accessibilityLabel("Rotate 90° Left")
                    .accessibilityIdentifier("moveBar.rotate90LeftButton")
                iconButton("rotate.left", badge: "45") { canvasManager.rotateFloating(eighths: -1) }
                    .accessibilityLabel("Rotate 45° Left")
                    .accessibilityIdentifier("moveBar.rotate45LeftButton")
                iconButton("rotate.right", badge: "45") { canvasManager.rotateFloating(eighths: 1) }
                    .accessibilityLabel("Rotate 45° Right")
                    .accessibilityIdentifier("moveBar.rotate45RightButton")
                iconButton("rotate.right") { canvasManager.rotateFloating(eighths: 2) }
                    .accessibilityLabel("Rotate 90° Right")
                    .accessibilityIdentifier("moveBar.rotate90RightButton")

                divider

                iconButton("arrow.uturn.backward", enabled: canvasManager.canResetFloating) {
                    canvasManager.resetFloating()
                }
                .accessibilityLabel("Reset")
                .accessibilityIdentifier("moveBar.resetButton")

                divider

                Picker("Mode", selection: Binding(
                    get: { canvasManager.transformMode },
                    set: { canvasManager.setTransformMode($0) }
                )) {
                    ForEach(TransformMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                // Four segments since Puppet (TODO 12): wide enough that none of them truncates.
                .frame(minWidth: 280)
                .accessibilityIdentifier("moveBar.modePicker")

                divider

                Button("Done") { canvasManager.commitAnyFloatingPiece() }
                    .foregroundColor(.blue)
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("moveBar.doneButton")
            }

            precisionRow

            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundColor(.gray)
                    .accessibilityIdentifier("moveBar.modeCaption")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.25)).frame(width: 1, height: 24)
    }

    /// **TODO item (14) — "Keep Full Precision".** Named for what the artist gets rather than for what
    /// it stores: `CanvasManager.preserveMovePrecision` is the flag, `float32` is the layout, and
    /// neither is a thing anybody drawing has an opinion about. What they *do* have an opinion about
    /// is shrinking a drawing, saving, coming back and finding it grew back rough.
    ///
    /// **The row is the two switches and nothing else** (TODO (137)): each is named for what it does to
    /// the piece, which is all a switch needs to say, and prose beside them is vertical space the
    /// dock cannot spare. **Under a folder's box it is the two switches and one more control** — which
    /// cels the box moves (TODO (135)) — for the same reason: it is a rule about what this Move writes,
    /// so it sits with the others rather than in a row of its own.
    ///
    /// Never disabled. There is no piece it cannot apply to — a fill, a text box and a placed image
    /// simply have no samples to keep, and the strokes beside them in the same lasso still do.
    ///
    /// **"Keep Stroke Width" sits beside it — TODO (75)**, the same shape for the same kind of thing:
    /// a rule about what a Move writes, named for what the artist gets. Off, a scaled piece's strokes
    /// scale with it (LASSO_MOVE.md §5.17, the ruling and the default); on, they keep the width they
    /// were drawn at. `CanvasManager.keepsStrokeWidthOnMove` carries the one limit — a keystoned
    /// stroke has no single width to keep.
    ///
    /// **Everything in the row has to fit `BottomDock.preferredWidth` at its own size**, Center and 1:1 or the
    /// folder picker included: a squeezed control wraps, and the bar grows up over the box it serves. That is
    /// what the smaller labels and the tighter spacing are for.
    private var precisionRow: some View {
        HStack(alignment: .center, spacing: 10) {
            Toggle(isOn: $canvasManager.keepsStrokeWidthOnMove) {
                Text("Keep Stroke Width").font(.subheadline).foregroundColor(.white)
            }
            .tint(.blue)
            .fixedSize()
            .accessibilityIdentifier("moveBar.keepStrokeWidthToggle")

            divider

            Toggle(isOn: $canvasManager.preserveMovePrecision) {
                Text("Keep Full Precision").font(.subheadline).foregroundColor(.white)
            }
            .tint(.blue)
            .fixedSize()
            .accessibilityIdentifier("moveBar.keepFullPrecisionToggle")

            if let lift = canvasManager.vectorFloat?.folder {
                divider
                Picker("Frames", selection: Binding(
                    get: { lift.scope },
                    set: { canvasManager.setFolderMoveScope($0) }
                )) {
                    ForEach(FolderMoveScope.allCases) { scope in
                        Text(scope.displayName).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .frame(minWidth: 170)
                .accessibilityIdentifier("moveBar.folderScopePicker")
            }

            if canvasManager.floatHoldsPlacedMedia {
                divider
                placementButton("Center", symbol: "scope", placement: .centred)
                    .accessibilityLabel("Center on Canvas")
                    .accessibilityIdentifier("moveBar.centerButton")
                placementButton("1:1", symbol: nil, placement: .actualSize)
                    .accessibilityLabel("Actual Size, One to One")
                    .accessibilityIdentifier("moveBar.actualSizeButton")
            }

            // The Select bar's two verbs, drawn as it draws them (owner, Dec 14: *"the move menu should
            // also have a clear button and duplicate button like the select menu"*). Not offered on a box
            // that poses or grades: it holds no drawing.
            if canvasManager.floatHoldsDrawing {
                Spacer(minLength: 0)
                actionTab("Duplicate", symbol: "plus.square.on.square",
                          enabled: canvasManager.floatDuplicateUnavailableReason == nil) {
                    canvasManager.duplicateFloatingPiece()
                }
                .accessibilityIdentifier("moveBar.duplicateButton")
                actionTab("Clear", symbol: "xmark.square",
                          enabled: canvasManager.floatClearUnavailableReason == nil) {
                    canvasManager.clearFloatingDrawing()
                }
                .accessibilityIdentifier("moveBar.clearButton")
            }
        }
    }

    private func actionTab(_ title: String, symbol: String, enabled: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: symbol).font(.subheadline)
                Text(title).font(.caption2)
            }
            .foregroundColor(.white)
            .frame(minWidth: 44)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    /// **Center and 1:1 — TODO (150).** Offered only while the box holds exactly one picture, video or
    /// stream (`CanvasManager.floatHoldsPlacedMedia`), and off when the picture is already there,
    /// which is Reset's rule: a control that is on does something.
    private func placementButton(_ title: String, symbol: String?, placement: MediaPlacement) -> some View {
        let enabled = canvasManager.canPlaceFloatedMedia(placement)
        return Button {
            canvasManager.placeFloatedMedia(placement)
        } label: {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.14))
            .cornerRadius(8)
            .fixedSize()
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    /// `enabled: false` uses `.disabled` rather than dropping the button, so the row does not reflow
    /// under the artist's finger — and so an XCUITest can assert the button is *there and off* rather
    /// than merely absent. Reset is the only caller that passes it today.
    private func iconButton(_ system: String, badge: String? = nil, enabled: Bool = true,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: system)
                    .font(.title3)
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                if let badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.trailing, 1)
                }
            }
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }
}
