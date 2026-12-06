import SwiftUI

/// Interpolate mode's options popover, hung off the timeline's own interpolate button.
///
/// There is no "Interpolate Mode" switch in here, and that is the point. The button behaves like
/// every other tool in the app: the first tap turns the mode *on*, and a second tap — once it is
/// already on — opens this. A panel whose first control was a switch that turned on the mode you had
/// to already be in to see it was redundant, and the product owner called it (2026-08-01).
///
/// What is left is what an artist reaches for deliberately rather than mid-flow: dropping the
/// reference selection, and leaving the mode. Everything the workflow *does*
/// is `InterpolateBar`, on the bottom dock.
///
/// The panel is deliberately thin: every decision it can make is made in
/// `CanvasManager+Interpolation`, so the same workflow is testable without a view.
struct InterpolatePanel: View {
    @ObservedObject var canvasManager: CanvasManager

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !canvasManager.interpolationReferences.isEmpty {
                Button("Clear References") { canvasManager.interpolationReferences.removeAll() }
                    .font(.caption)
                    .accessibilityIdentifier("interpolate.clearReferences")
            }

            Divider().overlay(Color.white.opacity(0.2))

            Button("Exit Interpolate Mode", role: .destructive) {
                canvasManager.exitInterpolateMode()
            }
            .font(.caption)
            .accessibilityIdentifier("interpolate.exitMode")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
