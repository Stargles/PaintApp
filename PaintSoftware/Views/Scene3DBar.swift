import SwiftUI

/// **The 3D bar** (FIGURE_3D.md §5.6–§5.7): in the Select panel's place while a figure is selected. The figure's
/// name, **Camera View** (the free view back to the shot), **Camera to View** (the shot becomes the free view, one
/// undo step) and **Done** (puts the figure down — one of the session's six leave triggers). While the free view is
/// not the shot, the badge *"Looking around — not the shot"* stands over the bar, and the canvas draws the shot's
/// frame dashed.
///
/// One row at the owner's 1080 × 810 (`BottomDock.width(in:)` gives 760 there; the row needs ~560). Posing, the
/// Lens slider and the style switches are later steps' rows (A3, A4).
struct Scene3DBar: View {
    @ObservedObject var canvasManager: CanvasManager
    let selection: Scene3DSelection

    var body: some View {
        VStack(spacing: 0) {
            if selection.lookingAround {
                Text("Looking around — not the shot")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.yellow))
                    .padding(.top, 8)
                    .accessibilityIdentifier("scene3D.badge")
            }
            HStack(spacing: 14) {
                Label(selection.figureName, systemImage: "figure.stand")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .accessibilityIdentifier("scene3D.figureName")
                Spacer(minLength: 4)
                barButton("Camera View", icon: "scope", identifier: "scene3D.cameraViewButton",
                          enabled: selection.lookingAround) { canvasManager.scene3DCameraView() }
                barButton("Camera to View", icon: "camera.viewfinder", identifier: "scene3D.cameraToViewButton",
                          enabled: selection.lookingAround) { canvasManager.scene3DCameraToView() }
                Spacer(minLength: 4)
                Button("Done") { canvasManager.leaveScene3D(.deselect) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.blue)
                    .accessibilityIdentifier("scene3D.doneButton")
            }
            .padding(.horizontal, BottomDock.rowHorizontalPadding)
            .padding(.vertical, 12)
        }
    }

    private func barButton(_ title: String, icon: String, identifier: String, enabled: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .foregroundColor(enabled ? .white : .white.opacity(0.3))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(enabled ? 0.12 : 0.05)))
        }
        .disabled(!enabled)
        .accessibilityIdentifier(identifier)
    }
}
