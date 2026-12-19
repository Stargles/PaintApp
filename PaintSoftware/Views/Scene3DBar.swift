import SwiftUI

/// **The 3D bar** (FIGURE_3D.md §5.6–§5.7): in the Select panel's place while a figure is selected. The figure's
/// name, **Camera View** (the free view back to the shot), **Camera to View** (the shot becomes the free view, one
/// undo step) and **Done** (puts the figure down — the only way out of the session but leaving the layer or the tool:
/// a tap on the canvas never leaves, owner Dec 7). On the shot the two camera buttons are greyed out; looking around,
/// they light and the canvas draws the shot's frame dashed (the badge that said so is gone: owner, Dec 7).
///
/// The Move tool's two modes (§5.8; owner, Dec 7): **Move and Rotate** (the default: the gizmo on the object) and
/// **Pose** (the dots, and rings round a tapped joint), a segmented control beside the name. The second row: **Mirror**
/// (Q15: in Pose the pose flips left to right; in Move and Rotate the figure mirrors across the shot's middle) and,
/// in Pose, **Pose** (stand, walk, run, reach, sit), **Hands** (open, relaxed, fist, point, grip — on the selected
/// hand, or both), **Reset Pose**, **Pin** (the selected hand or foot) and the tapped joint's name; once the figure is
/// animated, **On 1s / 2s / 3s** (A4: the step every curve of the layer is on); for a tapped hand a curl slider a
/// finger (Q7). No joint sliders (owner, Dec 7): a joint's rings turn it.
///
/// Laid out for the owner's 1080 × 810 (`BottomDock.width(in:)` gives 760 there). The lens is the left rail's dolly
/// zoom (`Scene3DRail`, owner Dec 7); the style switches are a later row.
struct Scene3DBar: View {
    @ObservedObject var canvasManager: CanvasManager
    let selection: Scene3DSelection

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Label(selection.figureName, systemImage: "figure.stand")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .accessibilityIdentifier("scene3D.figureName")
                modePicker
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
            .padding(.top, 12)
            .padding(.bottom, 6)
            poseRow
            if let curls = selection.curls { curlRow(curls) }
            Spacer(minLength: 6).frame(height: 6)
        }
    }

    /// **Move and Rotate | Pose** (§5.8 item 2): two buttons drawn as one control, the selected one filled.
    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach(Scene3DMode.allCases, id: \.self) { mode in
                let selected = selection.mode == mode
                Button { canvasManager.setScene3DMode(mode) } label: {
                    Text(mode == .moveRotate ? "Move & Rotate" : "Pose")
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundColor(selected ? .black : .white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.white : Color.clear))
                }
                .accessibilityIdentifier("scene3D.mode.\(mode.rawValue)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.12)))
    }

    /// Mirror; in Pose the pose and hand presets, Reset Pose and Pin.
    private var poseRow: some View {
        HStack(spacing: 10) {
            barButton("Mirror", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                      identifier: "scene3D.mirrorButton", enabled: true) { canvasManager.mirrorScene3DFigure() }
            if selection.mode == .pose { posingControls }
            if let step = selection.step {
                // On ones, twos or threes (§6, KEYFRAMES §2.10): offered once the figure is animated. A `CanvasMenu`,
                // never a SwiftUI `Menu`, as Pose and Hands above: UIKit's teardown of a `Menu` cancels the touch that
                // closes it, so a stroke begun outside an open one would be lost (`CanvasPresentationLogicTests`).
                CanvasMenu(.scene3DStepMenu, canvasManager: canvasManager, identifier: "scene3D.stepMenu",
                           value: "\(step)") {
                    ForEach(1...3, id: \.self) { n in
                        MenuItem("On \(n)s", isSelected: n == step, identifier: "scene3D.step.\(n)") {
                            canvasManager.setScene3DStep(n, layerID: selection.layerID)
                        }
                    }
                } label: { menuLabel("On \(step)s", icon: "film.stack") }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, BottomDock.rowHorizontalPadding)
        .padding(.vertical, 6)
    }

    /// Pose's own controls: the presets, Reset Pose, Pin and the tapped joint's name.
    @ViewBuilder private var posingControls: some View {
        // `CanvasMenu`, never a SwiftUI `Menu`: UIKit's teardown of a `Menu` cancels the touch that closes
        // it, so a stroke begun outside an open one would be lost (`CanvasPresentationLogicTests`).
        CanvasMenu(.scene3DPresetMenu, canvasManager: canvasManager, identifier: "scene3D.poseMenu") {
            ForEach(Mannequin.PosePreset.allCases, id: \.self) { preset in
                MenuItem(preset.rawValue.capitalized, identifier: "scene3D.pose.\(preset.rawValue)") {
                    canvasManager.applyScene3DPosePreset(preset)
                }
            }
        } label: { menuLabel("Pose", icon: "figure.walk") }
        CanvasMenu(.scene3DPresetMenu, canvasManager: canvasManager, identifier: "scene3D.handMenu") {
            ForEach(Hand.Preset.allCases, id: \.self) { preset in
                MenuItem(preset.rawValue.capitalized, identifier: "scene3D.hand.\(preset.rawValue)") {
                    canvasManager.applyScene3DHandPreset(preset)
                }
            }
        } label: { menuLabel(selection.joint?.hand == nil ? "Hands" : "Hand", icon: "hand.raised") }
        barButton("Reset Pose", icon: "arrow.counterclockwise", identifier: "scene3D.resetPoseButton",
                  enabled: true) { canvasManager.resetScene3DPose() }
        barButton(selection.pinned ? "Unpin" : "Pin", icon: selection.pinned ? "pin.slash" : "pin",
                  identifier: "scene3D.pinButton", enabled: selection.joint?.limb != nil) {
            canvasManager.toggleScene3DPin()
        }
        if let joint = selection.joint {
            Text(joint.title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
                .accessibilityIdentifier("scene3D.jointName")
        }
    }

    /// The tapped hand's curl a finger, thumb first (Q7).
    private func curlRow(_ curls: [Float]) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(zip(Hand.Finger.allCases, curls)), id: \.0) { finger, curl in
                VStack(spacing: 0) {
                    Slider(value: Binding(get: { Double(curl) },
                                          set: { canvasManager.setScene3DCurl(finger, to: Float($0)) }),
                           in: 0 ... 1, onEditingChanged: editing)
                        .accessibilityIdentifier("scene3D.curl.\(finger.rawValue)")
                    Text(finger.rawValue.capitalized).font(.caption2).foregroundColor(.white.opacity(0.8))
                }
            }
        }
        .padding(.horizontal, BottomDock.rowHorizontalPadding)
        .padding(.vertical, 4)
    }

    /// A curl slider went down or lifted: the hold begins, or its figure is written (one undo step).
    private func editing(_ began: Bool) {
        if began { canvasManager.beginScene3DSlider() } else { canvasManager.endScene3DSlider() }
    }

    private func menuLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline)
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.12)))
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
