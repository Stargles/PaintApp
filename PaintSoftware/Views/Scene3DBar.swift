import SwiftUI

/// **The 3D bar** (FIGURE_3D.md §5.6–§5.7): in the Select panel's place while a figure is selected. The figure's
/// name, **Camera View** (the free view back to the shot), **Camera to View** (the shot becomes the free view, one
/// undo step) and **Done** (puts the figure down — one of the session's six leave triggers). While the free view is
/// not the shot, the badge *"Looking around — not the shot"* stands over the bar, and the canvas draws the shot's
/// frame dashed.
///
/// Posing (§5.3, A3): a second row with **Pose** (stand, walk, run, reach, sit), **Hands** (open, relaxed, fist,
/// point, grip — on the selected hand, or both), **Reset Pose**, **Pin** (the selected hand or foot) and, once the figure
/// is animated, **On 1s / 2s / 3s** (A4: the step every curve of the layer is on); with a dot
/// tapped, the joint's own row of sliders (only its free angles), and for a hand a curl slider a finger (Q7).
///
/// Laid out for the owner's 1080 × 810 (`BottomDock.width(in:)` gives 760 there). The Lens slider and the style
/// switches are later rows.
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
            .padding(.top, 12)
            .padding(.bottom, 6)
            poseRow
            if let joint = selection.joint { jointRow(joint) }
            if let curls = selection.curls { curlRow(curls) }
            Spacer(minLength: 6).frame(height: 6)
        }
    }

    /// Pose and hand presets, Reset Pose and Pin.
    private var poseRow: some View {
        HStack(spacing: 10) {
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

    /// The tapped joint's free angles, each a slider over its box (§5.3's exact angles).
    private func jointRow(_ joint: Scene3DJointInfo) -> some View {
        HStack(spacing: 12) {
            Text(joint.title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
                .frame(width: 110, alignment: .leading)
                .accessibilityIdentifier("scene3D.jointName")
            ForEach(joint.axes, id: \.name) { axis in
                HStack(spacing: 6) {
                    Text(axis.name.rawValue).font(.caption).foregroundColor(.white.opacity(0.8))
                    Slider(value: Binding(get: { Double(axis.value) },
                                          set: { canvasManager.setScene3DJointAngle(axis.name, to: Float($0)) }),
                           in: Double(axis.range.lowerBound) ... Double(axis.range.upperBound),
                           onEditingChanged: editing)
                        .accessibilityIdentifier("scene3D.slider.\(axis.name.rawValue.lowercased())")
                    Text("\(Int(axis.value.rounded()))°")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.white)
                        .frame(width: 40, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, BottomDock.rowHorizontalPadding)
        .padding(.vertical, 4)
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

    /// A slider went down or lifted: the hold begins, or its figure is written (one undo step).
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
