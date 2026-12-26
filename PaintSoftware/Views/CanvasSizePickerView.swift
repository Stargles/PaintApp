import SwiftUI

struct CanvasSizePickerView: View {
    @ObservedObject var canvasManager: CanvasManager
    var onCreated: () -> Void
    /// Leaves the sheet without making a document — TODO (152). Nothing has been created by the time
    /// the artist is looking at this sheet (`createCanvas` is what makes the canvas), so the caller's
    /// whole answer is to show the gallery again.
    var onCancel: () -> Void

    @State private var widthText: String = String(CanvasSizePreset.initial.width)
    @State private var heightText: String = String(CanvasSizePreset.initial.height)
    @FocusState private var focusedField: Field?

    private enum Field {
        case width, height
    }

    private let minDimension = 1
    /// TODO.md item (13) raised this 8192 -> 16383; item (31) lowered it again, to 6000, because
    /// 16383 crashes on a brushstroke on a 3 GB device — MEASURED on the owner's own iPad 9, where a
    /// fresh document dies between 12000 and 13000 and 6000 is half of that. Item (86) then made the
    /// bound itself a function of the running device rather than that literal, so this reads whatever
    /// `CanvasManager.maxCanvasExtent` derives for the machine the app is on — see its doc comment
    /// and PERFORMANCE.md §15/§22.2 for the run and the fit.
    private let maxDimension = Int(CanvasManager.maxCanvasExtent)

    private var width: Int? { Int(widthText) }
    private var height: Int? { Int(heightText) }

    /// The presets this device can open — `CanvasSizePreset.all` held to the same ceiling the typed
    /// fields are, so no button here is a size the sheet would then refuse.
    private var presets: [CanvasSizePreset] { CanvasSizePreset.offered(withinExtent: maxDimension) }

    private var isValid: Bool {
        guard let width, let height else { return false }
        return (minDimension...maxDimension).contains(width) && (minDimension...maxDimension).contains(height)
    }

    /// Whether the *reason* the fields are invalid is specifically "too large" — as opposed to
    /// empty, non-numeric, or below `minDimension` — so the refusal can say why rather than just
    /// restating the range. TODO.md item (31): a size above `maxDimension` is refused because a
    /// canvas that big has been *watched* running the app out of memory on a 3 GB iPad, not for an
    /// arbitrary reason, and a refusal is never silent in this codebase.
    private var exceedsMaximum: Bool {
        if let width, width > maxDimension { return true }
        if let height, height > maxDimension { return true }
        return false
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // A scroll view that only scrolls when it must: on a small iPad the presets would otherwise
            // push Create off the bottom of the screen. `minHeight` keeps the content centred whenever it
            // does fit. **No field is focused on arrival**: the keyboard moves nothing (`ContentView`), so a
            // number pad raised by the sheet itself would sit over Create before the artist had asked to
            // type a size, and a preset needs no keyboard.
            GeometryReader { proxy in
                ScrollView {
                    content
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            Button("Cancel", action: onCancel)
                .padding()
                .accessibilityIdentifier("sizePicker.cancelButton")
        }
    }

    private var content: some View {
        VStack(spacing: 30) {
            Text("Create New Canvas")
                .font(.largeTitle)
                .fontWeight(.bold)
                .foregroundColor(.white)

            VStack(spacing: 15) {
                Text("Canvas Size")
                    .font(.headline)
                    .foregroundColor(.gray)

                HStack(spacing: 12) {
                    dimensionField("Width", text: $widthText, field: .width)
                    Text("x")
                        .foregroundColor(.gray)
                    dimensionField("Height", text: $heightText, field: .height)
                }
                .padding(.horizontal, 50)

                if !isValid {
                    if exceedsMaximum {
                        // Says *why*, not just *what*, and says it as something seen rather than
                        // calculated: PERFORMANCE.md §15 is the device run behind this number — one
                        // brushstroke on a canvas past roughly twice this size was watched killing
                        // the app on the 3 GB iPad this bound is set for.
                        Text("Canvases above \(maxDimension) have been measured running this iPad out "
                             + "of memory mid-brushstroke, so this size isn't offered.")
                            .font(.caption)
                            .foregroundColor(.red)
                            .accessibilityIdentifier("sizePicker.tooLargeMessage")
                    } else {
                        Text("Enter values between \(minDimension) and \(maxDimension)")
                            .font(.caption)
                            .foregroundColor(.red)
                            .accessibilityIdentifier("sizePicker.validationMessage")
                    }
                }
            }

            presetGrid

            Button(action: createCanvas) {
                Text("Create Canvas")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(isValid ? Color.blue : Color.blue.opacity(0.4))
                    .cornerRadius(10)
            }
            .disabled(!isValid)
            .accessibilityIdentifier("sizePicker.createButton")
            .padding(.horizontal, 50)
        }
        .padding()
    }

    /// TODO (152): a preset *fills the two fields* and creates nothing, so the artist can still nudge
    /// a number before Create, and the fields stay the single place the size is read from.
    private var presetGrid: some View {
        VStack(spacing: 12) {
            Text("Presets")
                .font(.headline)
                .foregroundColor(.gray)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(presets) { preset in presetButton(preset) }
            }
        }
        .padding(.horizontal, 50)
    }

    private func presetButton(_ preset: CanvasSizePreset) -> some View {
        let isSelected = width == preset.width && height == preset.height
        return Button {
            widthText = String(preset.width)
            heightText = String(preset.height)
            // The number pad has nothing left to do, and it is covering the rest of the sheet.
            focusedField = nil
        } label: {
            VStack(spacing: 2) {
                Text(preset.dimensions)
                    .font(.subheadline.weight(.semibold))
                Text(preset.name)
                    .font(.caption)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isSelected ? Color.blue : Color.white.opacity(0.12))
            .cornerRadius(10)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("sizePicker.preset.\(preset.id)")
    }

    private func dimensionField(_ title: String, text: Binding<String>, field: Field) -> some View {
        TextField(title, text: text)
            .textFieldStyle(RoundedBorderTextFieldStyle())
            .keyboardType(.numberPad)
            .multilineTextAlignment(.center)
            .focused($focusedField, equals: field)
            .accessibilityIdentifier(field == .width ? "sizePicker.widthField" : "sizePicker.heightField")
    }

    private func createCanvas() {
        guard let width, let height, isValid else { return }
        canvasManager.canvasSize = CGSize(width: width, height: height)
        canvasManager.addVectorLayer()
        // Inert unless an XCUITest passed `-uiTestSeedColorHistory`: a full Recent strip, which only
        // twenty painted strokes in twenty colours would otherwise fill.
        UITestSeeds.seedColorHistoryIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedMovedTransformLayer` — a Move layer above the
        // drawing layer, first because everything the seeds below place has to land under it.
        UITestSeeds.seedMovedTransformLayerIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedVideo` — see `UITestSeeds` for why a video
        // has to land here rather than through the picker every real import uses.
        UITestSeeds.seedVideoIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedImage` — a picture held in the Move box, which
        // the photo picker cannot give a test.
        UITestSeeds.seedImageIfRequested(into: canvasManager)
        UITestSeeds.seedRasterCrossIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestPrimeImage` or `-uiTestPrimeVideo` — the pen's twin of
        // the two seeds above: the media primed for a drag rather than already placed.
        UITestSeeds.primeImageIfRequested(into: canvasManager)
        UITestSeeds.primeVideoIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedKeyframedMove` — TODO (53)'s document, which
        // takes a dozen gestures across three panels to author and one call to state.
        UITestSeeds.seedKeyframedMoveIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedHoldAfterMove` — TODO (54)'s document, the same
        // shape with its last pose key at frame 4, so the tail of the scene is a hold.
        UITestSeeds.seedHoldAfterMoveIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedPlainAnimation` — the owner's `Test1`, and the
        // one seed here whose whole point is that Core Animation *can* draw it.
        UITestSeeds.seedPlainAnimationIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedHideScene` — TODO 190's Test1: a graded layer and two
        // heavy layers above the active one, in one folder.
        UITestSeeds.seedHideSceneIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedPendingLine` — TODO (121)'s smart-shape line
        // with one end off the canvas, which a synthetic touch cannot hold still long enough to make.
        UITestSeeds.seedPendingLineIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedPendingRectangle` — TODO (151)'s smart shape with
        // a rotate knob, for the same reason.
        UITestSeeds.seedPendingRectangleIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedGuidedIntervals` — two interpolated intervals of an
        // L moving right, for the live-drag and Liquify-refusal UI tests.
        UITestSeeds.seedGuidedIntervalsIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedInbetween <scene>` — TODO 40's rotating cube,
        // bending arm and guided ball, generated, for the pictures the new engine is judged by.
        UITestSeeds.seedInbetweenIfRequested(into: canvasManager)
        LiquifyRasterUITestSeeds.seedIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedToolScene` — the timed tool sweep's Test1
        // (`ToolLatencyUITests`).
        ToolSceneSeed.seedIfRequested(into: canvasManager)
        // Inert unless an XCUITest passed `-uiTestSeedSound` — Add → Import Sound's verb on a silent file, for
        // `seedVideoIfRequested`'s reason (the Files picker is another process). Last, so it sounds over
        // whatever scene the seeds above laid down (the playcheck's included).
        UITestSeeds.seedSoundIfRequested(into: canvasManager)
        onCreated()
    }
}
