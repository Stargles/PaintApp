import SwiftUI

/// **The left rail while a 3D object is selected** (owner, Dec 7: *"dolly zoom control in place of the left sliders …
/// buttons below it: infinite focal length and cardinal views"*). In place of the size and opacity sliders, on the same
/// 44-pt rail (`SideToolbar.railWidth`):
/// - **the dolly-zoom control** — hold it and move the finger up or down: the free view's focal length and distance
///   change together, so the subject keeps its size (`Scene3DFreeView.dollyZoomed`). Up is a longer lens, down a wider
///   one; the caption reads the lens in mm while the finger moves (this view's own number: the manager publishes it
///   only at the lift, so a tick costs no editor-wide pass). Greyed out while the view is orthographic;
/// - **∞** — infinite focal length (orthographic), a toggle;
/// - **the six cardinal views**, as in Blender: Front, Back, Left, Right, Top, Bottom.
///
/// Every one moves the free view only (§5.4, Q3): **Camera to View** makes it the shot.
struct Scene3DRail: View {
    @ObservedObject var canvasManager: CanvasManager
    let selection: Scene3DSelection

    /// The lens the caption shows while the control is held; nil when the finger is up.
    @State private var heldLens: Float?
    @State private var baseLens: Float = 50

    var body: some View {
        VStack(spacing: 10) {
            dollyControl
            Button(action: canvasManager.toggleScene3DOrthographic) {
                VStack(spacing: 1) {
                    Text("∞").font(.system(size: 17, weight: .semibold))
                    Text("Ortho").font(.system(size: 9)).minimumScaleFactor(0.6)
                }
                .foregroundColor(selection.lens == nil ? .black : .white)
                .frame(width: 38, height: 34)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(selection.lens == nil ? Color.orange : Color.white.opacity(0.12)))
            }
            .accessibilityIdentifier("scene3D.orthographicButton")
            .accessibilityValue(selection.lens == nil ? "on" : "off")
            VStack(spacing: 4) {
                ForEach(Scene3DFreeView.Cardinal.allCases, id: \.self) { side in
                    Button { canvasManager.scene3DLook(from: side) } label: {
                        Text(side.rawValue.capitalized)
                            .font(.system(size: 9, weight: .medium))
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                            .foregroundColor(.white)
                            .frame(width: 38, height: 24)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.12)))
                    }
                    .accessibilityIdentifier("scene3D.view.\(side.rawValue)")
                }
            }
        }
    }

    /// Hold and move up or down; the lens in mm under it.
    private var dollyControl: some View {
        let enabled = selection.lens != nil
        let shown = heldLens ?? selection.lens
        return VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(heldLens == nil ? 0.12 : 0.28))
                VStack(spacing: 6) {
                    Image(systemName: "chevron.up")
                    Image(systemName: "camera.aperture").font(.system(size: 15))
                    Image(systemName: "chevron.down")
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(enabled ? .white : .white.opacity(0.3))
            }
            .frame(width: 38, height: 130)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { drag in
                    guard enabled else { return }
                    if heldLens == nil {
                        baseLens = selection.lens ?? 50
                        heldLens = baseLens
                        canvasManager.beginScene3DDollyZoom()
                    }
                    let dy = drag.translation.height
                    heldLens = Scene3DFreeView.dollyZoomed(Engine3D.Camera(lens: baseLens), by: dy).lens
                    canvasManager.dollyZoomScene3D(by: dy)
                }
                .onEnded { _ in
                    guard heldLens != nil else { return }
                    heldLens = nil
                    canvasManager.endScene3DDollyZoom()
                })
            .accessibilityElement()
            .accessibilityIdentifier("scene3D.dollyZoom")
            .accessibilityValue(shown.map { "\(Int($0.rounded())) mm" } ?? "orthographic")
            Text(shown.map { "\(Int($0.rounded())) mm" } ?? "∞")
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundColor(.white)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .accessibilityIdentifier("scene3D.lensCaption")
        }
    }
}
