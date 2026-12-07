import SwiftUI

/// **The picked sound clip's card on the bottom dock** — FILM_AND_SOUND.md §3.3, step F4b: its volume and its
/// fades, one line each in the dock's slider row (`BottomDock`'s columns), as a video editor's clip inspector.
///
/// Each slider is one undo step from touch-down to lift (`CanvasManager.beginSoundGesture` …
/// `endSoundGesture`); every value it writes is `SoundEdit`'s, which keeps it in range. Shown while a clip is
/// picked (`selectedSoundClipID`); Done, picking nothing, or the clip going puts it away.
struct SoundClipBar: View {
    @ObservedObject var canvasManager: CanvasManager
    let clipID: UUID

    /// The longest fade the sliders offer, in seconds: the clip's length, capped so a long recording's slider
    /// still moves in useful steps.
    static let longestFade: Double = 10

    var body: some View {
        if let clip = SoundEdit.clip(clipID, in: canvasManager.soundTracks) {
            let length = max(clip.sourceOut.seconds - clip.sourceIn.seconds, 0.001)
            let fadeRange = 0...min(length, Self.longestFade)
            VStack(spacing: 2) {
                header
                sliderRow("Volume", clip.gain, SoundEdit.gainRange, "volume", label: .soundVolume,
                          readout: String(format: "%+.0f dB", clip.gain)) {
                    canvasManager.setSoundClipGain(clipID, dB: $0)
                }
                sliderRow("Fade In", clip.fadeIn.seconds, fadeRange, "fadeIn", label: .soundFades,
                          readout: String(format: "%.2f s", clip.fadeIn.seconds)) {
                    canvasManager.setSoundClipFades(clipID, fadeIn: $0, fadeOut: clip.fadeOut.seconds)
                }
                sliderRow("Fade Out", clip.fadeOut.seconds, fadeRange, "fadeOut", label: .soundFades,
                          readout: String(format: "%.2f s", clip.fadeOut.seconds)) {
                    canvasManager.setSoundClipFades(clipID, fadeIn: clip.fadeIn.seconds, fadeOut: $0)
                }
            }
            .padding(.vertical, 8)
        }
    }

    private var header: some View {
        HStack {
            Image(systemName: "waveform")
                .foregroundColor(.teal)
            Text(trackName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
            Spacer()
            Button("Done") { canvasManager.selectSoundClip(nil) }
                .font(.system(size: 13, weight: .semibold))
                .accessibilityIdentifier("soundCard.done")
        }
        .padding(.horizontal, BottomDock.rowHorizontalPadding)
        .padding(.bottom, 2)
    }

    private var trackName: String {
        guard let place = SoundEdit.locate(clipID, in: canvasManager.soundTracks) else { return "Sound" }
        return canvasManager.soundTracks[place.track].name
    }

    /// One slider on one line — `EffectSettingsBar`'s row shape. The identifier rides the `Slider`, and its
    /// value is the plain number for a test to read.
    private func sliderRow(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ identifier: String,
                           label: HistoryActionLabel, readout: String,
                           onChange change: @escaping (Double) -> Void) -> some View {
        HStack(spacing: BottomDock.rowSpacing) {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(1)
                .frame(width: BottomDock.sliderLabelWidth, alignment: .leading)
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: change),
                   in: range) { editing in
                if editing { canvasManager.beginSoundGesture() } else { canvasManager.endSoundGesture(label) }
            }
            .accessibilityIdentifier("soundCard.\(identifier)")
            .accessibilityValue(String(format: "%.4f", value))
            Text(readout)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white)
                .lineLimit(1)
                .frame(width: BottomDock.sliderReadoutWidth, alignment: .trailing)
        }
        .padding(.horizontal, BottomDock.rowHorizontalPadding)
        .padding(.vertical, 2)
    }
}
