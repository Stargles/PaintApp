import SwiftUI

/// Interpolate mode's command bar, pinned directly above the animation timeline.
///
/// Everything the workflow *does* lives here — pick references, Generate/Reproject, scrub the
/// result, drop the recipe — because all of it is judged against the blocks sitting underneath.
/// Reaching up to a toolbar panel to press Generate and back down to see what it did is the wrong
/// shape for a workflow whose whole subject is the timeline. The mode's *settings* (thickness fade,
/// clear references, leaving the mode) are the timeline's own interpolate button's popover: set once,
/// not reached for mid-flow.
///
/// The layout is fixed by the product owner and the reasons are worth keeping. The timing bar is
/// the **top** row because it's the control that gets touched over and over, so it wants the edge
/// nearest the artist's eye rather than being buried under the buttons. The three commands are
/// **centred on Generate** — the one that gets pressed, and a centred group sits under the thumb of
/// a hand holding the iPad. The reference counter goes far left and Remove Interpolation far right,
/// so the two things that are read rather than pressed frame the group without crowding it.
///
/// Setting a reference is a button here rather than a press-and-hold on the block. Press-and-hold
/// was the first attempt and it was wrong — that gesture already means drag-reorder, so
/// mode-switching it cost the artist the ability to re-time blocks without leaving the mode, and
/// bought nothing over a button that is on screen the whole time anyway.
struct InterpolateBar: View {
    @ObservedObject var canvasManager: CanvasManager

    /// The refusal from the last Generate/Reproject attempt, shown until the artist changes
    /// something. `interpolationRefusalAtPlayhead` is also consulted live to disable the buttons, so
    /// this is only reached when a button was enabled and the attempt still failed.
    @State private var refusal: CanvasManager.InterpolationRefusal?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if activeRecipe != nil { timing }
            commandRow
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(white: 0.12))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
        }
        // No identifier on this container on purpose: an accessibility modifier on a SwiftUI
        // container can promote it to a single element and take its children out of the tree, which
        // is exactly what made the bar's own buttons unreachable from XCUITest.
    }

    /// Status on the left, commands centred on the bar, Commit and Remove on the right.
    ///
    /// `CommandRowLayout` rather than `Spacer`-padded thirds because only it centres the command
    /// group on the *bar*: with spacers it centres on whatever room the side content leaves, so
    /// Generate would slide sideways every time the reference count changed its own width. It was a
    /// `ZStack`, which centres too but never checks for room: on a portrait iPad 9 (810 pt) with a
    /// recipe, {Commit, Remove} ran under Reproject, drawn last, and Commit could not be tapped.
    private var commandRow: some View {
        CommandRowLayout {
            HStack(spacing: 10) {
                status
                if canvasManager.isRegisteringInterpolation {
                    ProgressView().controlSize(.small)
                    Text("Registering…")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                }
            }
            commands
            HStack(spacing: 10) {
                commitButton
                removeButton
            }
        }
    }

    // MARK: - Commands

    private var commands: some View {
        HStack(spacing: 10) {
            referenceButton
            command(title: "Generate", mode: .generate, emphasised: targetCelIsEmpty)
            command(title: "Reproject", mode: .reproject, emphasised: !targetCelIsEmpty)
        }
    }

    /// Flags or unflags the block under the playhead on the current layer. A selection, not a
    /// document edit — `toggleInterpolationReference` deliberately records no undo step.
    ///
    /// Unlike Generate this genuinely needs a block to exist: there is nothing to flag on an empty
    /// slot, and inventing a blank keyframe to hold the flag would quietly change the drawing.
    private var referenceButton: some View {
        Button(targetIsReference ? "Unset Reference" : "Set as Reference") {
            guard let at = canvasManager.interpolationTarget else { return }
            refusal = nil
            let cel = canvasManager.layers[at.layer].cels[at.cel]
            canvasManager.toggleInterpolationReference(celID: cel.id,
                                                       inLayer: canvasManager.layers[at.layer].id)
        }
        .buttonStyle(.bordered)
        .tint(targetIsReference ? .yellow : .accentColor)
        .disabled(canvasManager.interpolationTarget == nil)
        .accessibilityIdentifier("interpolate.setReference")
    }

    /// Generate and Reproject are two buttons and never one: they answer different intents ("make
    /// me an in-between" vs "nudge this drawing's timing") and conflating them is how the feature
    /// gets confusing. The likely one is emphasised from whether the cel already has a drawing, and
    /// the other stays available.
    ///
    /// Both act on the playhead rather than on a cel index, which is what lets Generate work from an
    /// empty slot — it creates the block first (`interpolateAtPlayhead`).
    private func command(title: String, mode: InterpolationMode, emphasised: Bool) -> some View {
        let refused = canvasManager.interpolationRefusalAtPlayhead(mode: mode)
        return Button(title) {
            refusal = canvasManager.interpolateAtPlayhead(mode: mode)
        }
        .buttonStyle(.borderedProminent)
        .tint(emphasised ? .accentColor : .gray)
        .disabled(refused != nil)
        .accessibilityIdentifier("interpolate.\(mode == .generate ? "generate" : "reproject")")
    }

    /// Bakes the frame into the cel and drops the recipe — Commit.
    ///
    /// **Beside Remove rather than in the centred group**, and both halves of that matter. It is not
    /// in the group because a fourth button there would push Generate off the bar's centre, which is
    /// the one thing the `ZStack` above exists to prevent. It is *next to Remove* because they are
    /// the two ways a recipe ends and the artist is choosing between them: Commit keeps the drawing
    /// and lets go of the link, Remove lets go of both. Remove stays furthest right, where it was.
    ///
    /// Shown only while there is a recipe, which is the same condition Remove uses and is deliberately
    /// the *cheap* one. `commitRefusal` would be the more precise gate, but it evaluates the recipe —
    /// an ARAP solve per motion group — and this body runs on every SwiftUI pass. So the button is
    /// offered whenever a recipe exists and reports its refusal on tap instead, exactly as `refusal`'s
    /// own comment describes.
    @ViewBuilder
    private var commitButton: some View {
        if activeRecipe != nil {
            Button("Commit") {
                refusal = canvasManager.commitInterpolationAtPlayhead()
            }
            .buttonStyle(.bordered)
            // Not destructive — nothing is lost that undo cannot return — but one-way in the sense
            // that matters to the artist: the frame stops being derived, so editing a keyframe will
            // no longer update it. Warm rather than red says "a decision" without saying "danger".
            .tint(.orange)
            .accessibilityIdentifier("interpolate.commit")
        }
    }

    /// Drops the recipe, leaving whatever content the cel already had — which for a derived
    /// in-between is nothing, so this reads as "undo the interpolation" without being undo.
    @ViewBuilder
    private var removeButton: some View {
        if activeRecipe != nil {
            Button("Remove Interpolation", role: .destructive) {
                guard let at = canvasManager.interpolationTarget else { return }
                refusal = nil
                canvasManager.removeInterpolation(layerIndex: at.layer, celIndex: at.cel)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .accessibilityIdentifier("interpolate.remove")
        }
    }

    @ViewBuilder
    private var status: some View {
        if let refusal {
            Text(refusal.message)
                .font(.caption)
                .foregroundColor(.orange)
                .lineLimit(2)
                .frame(maxWidth: 180, alignment: .leading)
                .accessibilityIdentifier("interpolate.refusal")
        } else {
            Text(referenceSummary)
                .font(.caption)
                .foregroundColor(.white.opacity(0.75))
                .lineLimit(2)
                .frame(maxWidth: 180, alignment: .leading)
                .accessibilityIdentifier("interpolate.referenceSummary")
        }
    }

    /// The `t` slider — the timing bar.
    ///
    /// `onEditingChanged` is the whole drag/release boundary: touch-down holds the in-between's recipe
    /// and selects `.preview` render quality, release writes the held `t` as one undo step and
    /// re-renders at `.full`. Both halves matter — a step per tick makes undo useless, and `.full` per
    /// tick makes the slider unusable on real art. **A tick is held, not written** (TODO (179)): the
    /// in-between's host draws it off the main thread, and nothing else in the editor re-renders.
    private var timing: some View {
        HStack(spacing: 10) {
            Text("Timing")
                .font(.caption.weight(.semibold))
                .foregroundColor(.white.opacity(0.7))
            Slider(
                value: Binding(
                    get: { Double(shownT ?? 0) },
                    set: { value in
                        guard let at = canvasManager.interpolationTarget else { return }
                        let cel = canvasManager.layers[at.layer].cels[at.cel]
                        canvasManager.setInterpolationT(CGFloat(value), forCel: cel.id,
                                                        inLayer: canvasManager.layers[at.layer].id)
                    }),
                in: 0...1,
                onEditingChanged: { editing in
                    if editing { canvasManager.beginInterpolationDrag() }
                    else { canvasManager.commitInterpolationDrag() }
                })
            .accessibilityIdentifier("interpolate.tSlider")
            TimingReadout(state: canvasManager.liveEditState, stored: activeRecipe?.t)
            guideControls
        }
    }

    /// **Guides** (INTERPOLATION_V2 §12 R4), on the timing row because both exist only while the playhead
    /// is on an in-between, and the command row is full. Guide arms the next canvas drag to draw one, from
    /// the object in the key before to where it lands in the key after; it stays armed for the next.
    /// Clear Guides drops the span's guides (one undo step); shown only while it has some.
    @ViewBuilder
    private var guideControls: some View {
        Button {
            canvasManager.toggleDrawingGuide()
        } label: {
            Label("Guide", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
        }
        .buttonStyle(.bordered)
        .tint(canvasManager.isDrawingGuide ? .teal : .gray)
        .accessibilityIdentifier("interpolate.guide")
        .accessibilityValue(canvasManager.isDrawingGuide ? "on" : "off")
        if !canvasManager.guidesAtPlayhead.isEmpty {
            Button("Clear Guides") { canvasManager.clearGuidesAtPlayhead() }
                .buttonStyle(.bordered)
                .tint(.teal)
                .accessibilityIdentifier("interpolate.clearGuides")
        }
    }

    /// The in-between's `t` as the canvas shows it — the slider's held value while a drag holds it.
    private var shownT: CGFloat? {
        if let held = canvasManager.liveEdit?.interpolation { return held.recipe.t }
        return activeRecipe?.t
    }

    // MARK: - Derived state

    private var activeRecipe: InterpolationRecipe? {
        canvasManager.interpolationTarget.flatMap {
            canvasManager.layers[$0.layer].cels[$0.cel].interpolation
        }
    }

    /// True when there is nothing on the target frame — including when there is no block there at
    /// all, which is the case Generate is emphasised for.
    private var targetCelIsEmpty: Bool {
        guard let at = canvasManager.interpolationTarget else { return true }
        return canvasManager.layers[at.layer].cels[at.cel].vector?.elements.isEmpty ?? true
    }

    private var targetIsReference: Bool {
        guard let at = canvasManager.interpolationTarget else { return false }
        return canvasManager.isInterpolationReference(
            celID: canvasManager.layers[at.layer].cels[at.cel].id,
            inLayer: canvasManager.layers[at.layer].id)
    }

    private var referenceSummary: String {
        let keyframes = canvasManager.interpolationKeyframes
        guard !keyframes.isEmpty else {
            return "Go to a keyframe and press Set as Reference."
        }
        let cels = canvasManager.interpolationReferences.count
        let spread = cels > keyframes.count ? " (\(cels) cels across layers)" : ""
        return "\(keyframes.count) reference\(keyframes.count == 1 ? "" : "s")\(spread)."
    }
}

/// **The Timing slider's number** — a view of its own so it can observe the held `t` (`LiveEditState`,
/// TODO (179)) and follow the finger without the bar, or the editor, re-rendering per tick.
private struct TimingReadout: View {
    @ObservedObject var state: LiveEditState
    let stored: CGFloat?

    var body: some View {
        Text(String(format: "%.2f", state.interpolationT ?? stored ?? 0))
            .font(.caption.monospacedDigit())
            .foregroundColor(.white.opacity(0.85))
            .frame(width: 34, alignment: .trailing)
    }
}

/// The command row's three parts — leading status, centred commands, trailing Commit/Remove — on one
/// line with the commands centred on the bar when the sides fit beside them, and otherwise the
/// commands centred on their own line with the sides on the line under it. Never overlapping: a part
/// drawn over another is a button the artist cannot press.
private struct CommandRowLayout: Layout {
    var spacing: CGFloat = 12
    var rowSpacing: CGFloat = 6

    private struct Parts {
        let leading: CGSize, centre: CGSize, trailing: CGSize
        func oneLine(in width: CGFloat, spacing: CGFloat) -> Bool {
            let side = max(leading.width, trailing.width)
            return centre.width + 2 * (side + spacing) <= width
        }
    }

    private func parts(_ subviews: Subviews, width: CGFloat?) -> Parts? {
        guard subviews.count == 3 else { return nil }
        let free = ProposedViewSize(width: width, height: nil)
        let centre = subviews[1].sizeThatFits(.unspecified)
        return Parts(leading: subviews[0].sizeThatFits(free),
                     centre: centre,
                     trailing: subviews[2].sizeThatFits(.unspecified))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let p = parts(subviews, width: proposal.width) else { return .zero }
        let oneLineWidth = p.centre.width + 2 * (max(p.leading.width, p.trailing.width) + spacing)
        let width = proposal.width ?? oneLineWidth
        if p.oneLine(in: width, spacing: spacing) {
            return CGSize(width: width, height: max(p.leading.height, p.centre.height, p.trailing.height))
        }
        let lower = max(p.leading.height, p.trailing.height)
        return CGSize(width: width, height: p.centre.height + (lower > 0 ? rowSpacing + lower : 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let p = parts(subviews, width: bounds.width) else { return }
        let lead = ProposedViewSize(p.leading), mid = ProposedViewSize(p.centre)
        let trail = ProposedViewSize(p.trailing)
        if p.oneLine(in: bounds.width, spacing: spacing) {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: lead)
            subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: mid)
            subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: trail)
            return
        }
        subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top, proposal: mid)
        let lowerMid = bounds.minY + p.centre.height + rowSpacing + max(p.leading.height, p.trailing.height) / 2
        subviews[0].place(at: CGPoint(x: bounds.minX, y: lowerMid), anchor: .leading, proposal: lead)
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: lowerMid), anchor: .trailing, proposal: trail)
    }
}
