import SwiftUI

/// `CanvasNotice`, drawn: a pill across the top of the canvas that dismisses itself.
///
/// Sized and placed to be readable without being in the way — it sits just under the top toolbar,
/// centred, and is only as wide as its text. It never covers the layer panel's rail, which matters
/// because two of the three notices are telling the artist to go and use it.
///
/// **Nothing about it blocks.** No `.alert`, no `.sheet`, no scrim: the canvas keeps its gestures
/// while this is up, so the stroke that raised the message can be retried on another layer without
/// dismissing anything first. Tapping it dismisses early; ignoring it dismisses on its own.
struct CanvasNoticeBanner: View {
    let notice: CanvasNotice
    /// Runs the notice's one-tap fix. Nil when the notice offers none.
    var onAction: (() -> Void)?
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))

            // The identifier rides the `Text` rather than the pill, and the reason is the trap
            // recorded in CLAUDE.md: a SwiftUI `.accessibilityIdentifier` on a *container*
            // propagates to its descendants and beats their own, so putting it on the `HStack`
            // would hand this name to the action button too and leave the button's own name
            // resolving to nothing. Same rule `LayerPanel.maskRow` follows for `maskSummary`.
            Text(notice.message)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("canvasNotice")
                // The case code, not the wording: a test that reads the visible sentence breaks the
                // day someone rephrases it, and the phrasing is the half most likely to be revised.
                .accessibilityValue(notice.code)

            if let title = notice.actionTitle, let onAction {
                Button(title, action: onAction)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Color(red: 0.42, green: 0.72, blue: 1))
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("canvasNotice.action")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.86))
                .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.45), radius: 14, y: 5)
        // The pill itself dismisses on tap — an early out for an artist who has read it, without
        // making that the only way it can go. The action button above sits *inside* this tappable
        // area and still wins, because SwiftUI delivers a tap to the innermost view that wants it.
        .contentShape(Capsule(style: .continuous))
        .onTapGesture(perform: onDismiss)
        .accessibilityElement(children: .contain)
    }

    private var icon: String {
        switch notice.kind {
        case .noLayers:         return "square.stack.3d.up.slash"
        case .hiddenLayer:      return "eye.slash"
        case .noDrawingSurface, .scene3DNotDrawable, .nodeInputLimit: return "nosign"
        case .historyUndo:      return "arrow.uturn.backward"
        case .historyRedo:      return "arrow.uturn.forward"
        case .nothingToPick, .nothingPaintedThere: return "eyedropper"
        // The lasso's own glyph rather than a warning triangle: the artist's loop is the thing the
        // message is about, and nothing has gone wrong with the app.
        case .nothingEnclosed:  return "lasso"
        // The same glyph for the same reason: the artist's loop, and the rule they picked for it, are
        // what the message is about.
        case .nothingWhollyInside: return "lasso"
        // And the loop's glyph again: the switch the artist has to flip is the loop's own rule.
        case .nothingToSubtractFrom: return "lasso"
        // And the tap's own: the objects the artist taps are what the message is about.
        case .nothingTappedToSubtractFrom: return "hand.tap"
        // And once more: the loop is what the artist has to redraw, so it is the loop's glyph rather
        // than the timeline's — the group is animated, but nothing about the fix is on the timeline.
        case .onlyPartOfAnAnimationGroup: return "lasso"
        // And its twin, whose fix is the same kind of thing done the other way round — a loop the
        // artist redraws smaller rather than larger.
        case .animationGroupNotAlone: return "lasso"
        // The timeline's own glyph: the message is about which frame the artist is standing on, and
        // the fix is a scrub rather than anything on the canvas.
        case .cannotMoveDerivedFrame, .cannotEditDerivedSelection, .cannotLiquifyDerivedFrame: return "film"
        // The timeline's glyph again: the frame the artist is standing on is why the picture waits.
        case .editShownOnRelease: return "film"
        // **The timeline's glyph rather than the lasso's, and that is the message itself.** Both of
        // these are about *when* rather than about what the loop caught: the change the artist just
        // made is invisible on the frame they are standing on by design, and the whole content of the
        // sentence is that it shows up when they scrub. The refusal shares it because its one way out
        // is also a scrub.
        case .animationGroupMembershipChanged, .animationGroupEditRefused: return "film"
        // The two cases in this switch where something genuinely has gone wrong — a save that did not
        // land, and a resize that found an element it could not read — so they get the warning
        // triangle none of the others use.
        case .saveFailed, .resizeRefused, .flipRefused: return "exclamationmark.triangle"
        // Not a warning: the resize did what was asked and this is the honest footnote about what
        // undoing it will and will not give back. The canvas glyph, because that is what changed.
        case .resizeResampled:  return "square.resize"
        // Not a warning: the resize did what was asked, and the glyph is the keyframe's own because
        // what the sentence is about is diamonds that have left the timeline.
        case .keyframesCropped: return "minus.diamond"
        // The timeline's glyph, `cannotMoveDerivedFrame`'s reason: the message is about which frame
        // the artist is standing on against where a bar is, and both ways out are on the timeline.
        case .moveOutsideTransformBlock: return "film"
        // The same sentence about the same timeline, one layer kind over.
        case .effectBoxOutsideBlock: return "film"
        // Not a warning either: the merge happened and gave the artist a layer. What the glyph says
        // is *which kind* of layer came back, which is the whole content of the message.
        case .mergedAsPixels:   return "square.on.square"
        // The third case where something genuinely has gone wrong, and it takes the warning triangle
        // for that reason: the artist asked for a fill and did not get one.
        case .fillNeedsMoreMemory, .liquifyNeedsMemory, .drawingSourceUnavailable, .rasterStorageFull, .fillMendingExceedsBudget: return "exclamationmark.triangle"
        // Sound that cannot play: the speaker, struck through.
        case .soundUnavailable: return "speaker.slash"
        case .fillsMended, .noFillGapsToMend: return "paintbrush.pointed"
        // A fourth: the artist asked to bake a video and an unreadable file or an empty crop
        // stopped it, which reads the same as the fill and the save refusals above.
        case .videoBakeRefused, .videoTimingRefused, .repeatPeriodRefused: return "exclamationmark.triangle"
        // And a fifth of the same shape: Bake on an animated block, refused.
        case .poseBakeRefused: return "exclamationmark.triangle"
        // A sixth: Bake on an effect, colour or transformation layer, refused.
        case .bakeRefused, .mergeNeedsADrawingBelow: return "exclamationmark.triangle"
        // Not a warning: the bake ran. The glyph is Bake's own, because the sentence is about what the
        // bake did not reach.
        case .bakedWithLeftovers: return "arrow.down.to.line"
        // Not a warning: nothing went wrong, the laptop simply has not sent a picture yet. The
        // screen glyph, which is what the artist is waiting on.
        case .streamBakeRefused: return "display"
        // Not a warning: nothing went wrong, the take simply caught nothing. The record glyph,
        // because the message is about the thing the artist was just doing and the fix — arm again
        // and touch a control this time — is that same button.
        case .recordingRefused: return "record.circle"
        // The same glyph, because it is the same button: this one says the recorder is *waiting*,
        // and what the artist does next is put a pencil on a slider.
        case .recordingArmed:   return "record.circle"
        }
    }
}
