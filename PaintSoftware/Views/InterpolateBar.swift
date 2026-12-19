import SwiftUI

/// Interpolate mode's command bar, a card on the bottom dock like Move's and Select's (TODO 191, owner,
/// Dec 5: *"the same type of menu that appears in the move or select"*) — `DrawingView.bottomDock`
/// decides when it has the dock, and `bottomDockCard` is its chrome.
///
/// Everything the workflow *does* lives here — pick references, Generate/Reproject, scrub the
/// result, drop the recipe — riding the timeline's top edge, because all of it is judged against the
/// blocks underneath. The mode's *settings* (clear references, leaving the mode) are the timeline's own
/// interpolate button's popover: set once, not reached for mid-flow.
///
/// The layout is fixed by the product owner and the reasons are worth keeping. The timing bar is
/// the **top** row because it's the control that gets touched over and over, so it wants the edge
/// nearest the artist's eye rather than being buried under the buttons. The three commands are
/// **centred on Generate** — the one that gets pressed, and a centred group sits under the thumb of
/// a hand holding the iPad. The reference counter goes far left and Remove Interpolation far right,
/// on the row under them, so the two things that are read rather than pressed frame the group
/// without crowding it.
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

    /// Timing, the commands, then status and the two ways a recipe ends. **Rows, not one line**: the
    /// card is at most `BottomDock.preferredWidth`, and the commands with Convert to Drawing and Remove
    /// beside them do not fit in it on any screen.
    var body: some View {
        VStack(spacing: 8) {
            if canvasManager.drawingPuppetIsUp {
                HStack {
                    Label(canvasManager.puppet?.committing == true ? "Applying bend…" : "Tap to pin. Drag to bend.", systemImage: "pin")
                        .font(.callout)
                    Spacer()
                    Button("Cancel") { canvasManager.cancelPuppet() }
                        .buttonStyle(.bordered)
                    Button("Done") { canvasManager.commitPuppet() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("interpolate.applyPuppet")
                }
                .disabled(canvasManager.puppet?.committing == true)
            } else {
                if activeRecipe != nil { timing }
                commands
                HStack(spacing: 10) {
                    status
                    if canvasManager.isRegisteringInterpolation {
                        ProgressView().controlSize(.small)
                        Text("Registering…")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.8))
                    }
                    Spacer(minLength: 10)
                    if activeRecipe == nil { pathButton }
                    convertButton
                    removeButton
                }
            }
        }
        .disabled(canvasManager.heldLiquify != nil)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        // No identifier on this container on purpose: an accessibility modifier on a SwiftUI
        // container can promote it to a single element and take its children out of the tree, which
        // is exactly what made the bar's own buttons unreachable from XCUITest.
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

    /// **Convert to Drawing** (AGENTS.md "Words"): the in-between becomes the cel's own drawing and the
    /// recipe goes. Beside Remove because they are the two ways a recipe ends and the artist is choosing
    /// between them: this keeps the drawing and lets go of the link, Remove lets go of both.
    ///
    /// Shown only while there is a recipe, which is the same condition Remove uses and is deliberately
    /// the *cheap* one. `commitRefusal` would be the more precise gate, but it evaluates the recipe,
    /// and this body runs on every SwiftUI pass. So the button is offered whenever a recipe exists and
    /// reports its refusal on tap instead, exactly as `refusal`'s own comment describes.
    @ViewBuilder
    private var convertButton: some View {
        if activeRecipe != nil {
            Button("Convert to Drawing") {
                refusal = canvasManager.commitInterpolationAtPlayhead()
            }
            .buttonStyle(.bordered)
            // Not destructive — nothing is lost that undo cannot return — but one-way in the sense
            // that matters to the artist: the frame stops being derived, so editing a key drawing will
            // no longer update it. Warm rather than red says "a decision" without saying "danger".
            .tint(.orange)
            .accessibilityIdentifier("interpolate.convertToDrawing")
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
            Button {
                guard canvasManager.commitAllInteractiveState() else { return }
                canvasManager.selectedTool = .liquify
            } label: { Image(systemName: "water.waves").frame(width: 34, height: 30) }
            .buttonStyle(.bordered)
            .tint(canvasManager.selectedTool == .liquify && !canvasManager.isDrawingGuide ? .teal : .gray)
            .accessibilityLabel("Liquify")
            .accessibilityIdentifier("interpolate.liquify")
            Button { canvasManager.beginDrawingPuppet() } label: {
                Image(systemName: "pin").frame(width: 34, height: 30)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Puppet Warp")
            .accessibilityIdentifier("interpolate.puppet")
            pathButton
            if !canvasManager.guidesAtPlayhead.isEmpty {
                Button("Clear Paths") { canvasManager.clearGuidesAtPlayhead() }
                    .buttonStyle(.bordered)
                    .tint(.teal)
                    .accessibilityIdentifier("interpolate.clearPaths")
            }
        }
    }

    /// Path shares the Timing row when there is a span to guide. On other frames it
    /// fits beside the reference summary without adding an empty row over the canvas.
    private var pathButton: some View {
        Button {
            canvasManager.toggleDrawingGuide()
        } label: {
            Label("Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
        }
        .buttonStyle(.bordered)
        .tint(canvasManager.isDrawingGuide ? .teal : .gray)
        .disabled(canvasManager.guideSpanAtPlayhead == nil)
        .accessibilityIdentifier("interpolate.path")
        .accessibilityValue(canvasManager.isDrawingGuide ? "on" : "off")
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
            return "Go to a key drawing and press Set as Reference."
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
